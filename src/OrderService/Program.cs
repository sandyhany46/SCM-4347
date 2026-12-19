using Grpc.Core;
using Grpc.Net.Client;
using InventoryService.Grpc;
using OrderService;
using System.Collections.Concurrent;

var builder = WebApplication.CreateBuilder(args);
var port = Environment.GetEnvironmentVariable("ORDER_PORT") ?? "5001";
builder.WebHost.UseUrls($"http://0.0.0.0:{port}");
var inventoryUrl = Environment.GetEnvironmentVariable("INVENTORY_GRPC_URL") ?? "http://localhost:5002";

builder.Services.AddSingleton(new InventoryApi.InventoryApiClient(GrpcChannel.ForAddress(inventoryUrl)));
builder.Services.AddSingleton<ConcurrentDictionary<Guid, Order>>();
builder.Services.AddSingleton<WebSocketHub>();
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen();

builder.Services.AddSoap();
var app = builder.Build();
app.UseSoap();
app.UseWebSockets();
app.UseSwagger();
app.UseSwaggerUI();

static IResult MapError(RpcException ex) => ex.StatusCode switch
{
    StatusCode.InvalidArgument => Results.BadRequest(new { error = ex.Status.Detail }),
    StatusCode.NotFound => Results.NotFound(new { error = ex.Status.Detail }),
    StatusCode.FailedPrecondition or StatusCode.AlreadyExists => Results.Conflict(new { error = ex.Status.Detail }),
    _ => Results.Json(new { error = "inventory service unavailable" }, statusCode: 503)
};

static Dictionary<string, string[]> Validate(string? customer, string? resource, int qty, bool needResource)
{
    var errors = new Dictionary<string, string[]>();
    if (string.IsNullOrWhiteSpace(customer)) errors["customerName"] = new[] { "required" };
    if (needResource && string.IsNullOrWhiteSpace(resource)) errors["resourceId"] = new[] { "required" };
    if (qty < 1 || qty > 10000) errors["quantity"] = new[] { "must be between 1 and 10000" };
    return errors;
}

static DateTime Deadline() => DateTime.UtcNow.AddSeconds(5);

app.MapGet("/ws", async (HttpContext ctx, WebSocketHub hub) =>
{
    if (!ctx.WebSockets.IsWebSocketRequest)
    {
        ctx.Response.StatusCode = 400;
        return;
    }
    using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
    await hub.HandleAsync(ws, ctx.RequestAborted);
});

var orders = app.MapGroup("/api/orders");

orders.MapPost("/", async (CreateOrderRequest req, InventoryApi.InventoryApiClient inv, ConcurrentDictionary<Guid, Order> store, WebSocketHub hub) =>
{
    var errors = Validate(req.CustomerName, req.ResourceId, req.Quantity, true);
    if (errors.Count > 0) return Results.ValidationProblem(errors);
    var id = Guid.NewGuid();
    try
    {
        var r = await inv.ReserveAsync(new ReserveRequest { ReservationId = id.ToString(), ResourceId = req.ResourceId, Quantity = req.Quantity }, deadline: Deadline());
        var order = new Order { Id = id, CustomerName = req.CustomerName!, ResourceId = req.ResourceId!, Quantity = req.Quantity, Status = "Active", CreatedAt = DateTime.UtcNow };
        store[id] = order;
        await hub.NotifyAsync(id, order.ResourceId, "OrderCreated", r.Remaining);
        return Results.Created($"/api/orders/{id}", new { order, remainingCapacity = r.Remaining });
    }
    catch (RpcException ex) { return MapError(ex); }
});

orders.MapGet("/", (ConcurrentDictionary<Guid, Order> store) => Results.Ok(store.Values.OrderBy(o => o.CreatedAt)));

orders.MapGet("/{id:guid}", (Guid id, ConcurrentDictionary<Guid, Order> store) =>
    store.TryGetValue(id, out var o) ? Results.Ok(o) : Results.NotFound(new { error = "order not found" }));

orders.MapPut("/{id:guid}", async (Guid id, UpdateOrderRequest req, InventoryApi.InventoryApiClient inv, ConcurrentDictionary<Guid, Order> store, WebSocketHub hub) =>
{
    if (!store.TryGetValue(id, out var order)) return Results.NotFound(new { error = "order not found" });
    if (order.Status != "Active") return Results.Conflict(new { error = "order is cancelled" });
    var errors = Validate(req.CustomerName, null, req.Quantity, false);
    if (errors.Count > 0) return Results.ValidationProblem(errors);
    try
    {
        var r = await inv.AdjustAsync(new AdjustRequest { ReservationId = id.ToString(), NewQuantity = req.Quantity }, deadline: Deadline());
        order.Quantity = req.Quantity;
        order.CustomerName = req.CustomerName!;
        await hub.NotifyAsync(id, order.ResourceId, "OrderUpdated", r.Remaining);
        return Results.Ok(new { order, remainingCapacity = r.Remaining });
    }
    catch (RpcException ex) { return MapError(ex); }
});

orders.MapDelete("/{id:guid}", async (Guid id, InventoryApi.InventoryApiClient inv, ConcurrentDictionary<Guid, Order> store, WebSocketHub hub) =>
{
    if (!store.TryGetValue(id, out var order)) return Results.NotFound(new { error = "order not found" });
    if (order.Status != "Active") return Results.Conflict(new { error = "order already cancelled" });
    try
    {
        var rel = await inv.ReleaseAsync(new ReleaseRequest { ReservationId = id.ToString() }, deadline: Deadline());
        order.Status = "Cancelled";
        await hub.NotifyAsync(id, order.ResourceId, "OrderCancelled", rel.Remaining);
        return Results.NoContent();
    }
    catch (RpcException ex) { return MapError(ex); }
});

app.MapPost("/api/reset", async (InventoryApi.InventoryApiClient inv, ConcurrentDictionary<Guid, Order> store) =>
{
    try
    {
        await inv.ResetAsync(new ResetRequest(), deadline: Deadline());
        store.Clear();
        return Results.Ok(new { status = "reset" });
    }
    catch (RpcException ex) { return MapError(ex); }
});

app.Run();
