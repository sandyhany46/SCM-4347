using InventoryService.Services;
using Microsoft.AspNetCore.Server.Kestrel.Core;

var builder = WebApplication.CreateBuilder(args);
var port = int.Parse(Environment.GetEnvironmentVariable("INVENTORY_PORT") ?? "5002");
builder.WebHost.ConfigureKestrel(o => o.ListenAnyIP(port, l => l.Protocols = HttpProtocols.Http2));
builder.Services.AddGrpc();
builder.Services.AddSingleton<InventoryStore>();

var app = builder.Build();
app.MapGrpcService<InventoryGrpcService>();
app.Run();
