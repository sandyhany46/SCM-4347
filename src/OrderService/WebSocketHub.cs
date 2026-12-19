using System.Collections.Concurrent;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using Grpc.Core;
using InventoryService.Grpc;

namespace OrderService;

public class WebSocketHub
{
    private sealed class Client
    {
        public required WebSocket Socket { get; init; }
        public HashSet<string> Resources { get; } = new();
        public SemaphoreSlim SendLock { get; } = new(1, 1);
    }

    private readonly ConcurrentDictionary<Guid, Client> _clients = new();
    private readonly InventoryApi.InventoryApiClient _inv;

    public WebSocketHub(InventoryApi.InventoryApiClient inv) { _inv = inv; }

    public async Task HandleAsync(WebSocket socket, CancellationToken ct)
    {
        var clientId = Guid.NewGuid();
        var client = new Client { Socket = socket };
        _clients[clientId] = client;
        var buffer = new byte[4096];
        try
        {
            while (socket.State == WebSocketState.Open)
            {
                using var ms = new MemoryStream();
                WebSocketReceiveResult result;
                do
                {
                    result = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), ct);
                    if (result.MessageType == WebSocketMessageType.Close)
                    {
                        await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);
                        return;
                    }
                    ms.Write(buffer, 0, result.Count);
                } while (!result.EndOfMessage);

                await HandleMessageAsync(client, Encoding.UTF8.GetString(ms.ToArray()));
            }
        }
        catch (OperationCanceledException) { }
        catch (WebSocketException) { }
        finally { _clients.TryRemove(clientId, out _); }
    }

    private async Task HandleMessageAsync(Client client, string text)
    {
        string? action = null;
        string? resourceId = null;
        try
        {
            using var doc = JsonDocument.Parse(text);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
            {
                await SendAsync(client, Json(new { type = "error", message = "message must be a JSON object" }));
                return;
            }
            if (root.TryGetProperty("action", out var a) && a.ValueKind == JsonValueKind.String) action = a.GetString();
            if (root.TryGetProperty("resourceId", out var r) && r.ValueKind == JsonValueKind.String) resourceId = r.GetString();
        }
        catch (JsonException)
        {
            await SendAsync(client, Json(new { type = "error", message = "invalid JSON" }));
            return;
        }

        if (action != "subscribe")
        {
            await SendAsync(client, Json(new { type = "error", message = "unknown action, expected 'subscribe'" }));
            return;
        }
        if (string.IsNullOrWhiteSpace(resourceId))
        {
            await SendAsync(client, Json(new { type = "error", message = "resourceId is required" }));
            return;
        }

        try
        {
            await _inv.GetAvailabilityAsync(new AvailabilityRequest { ResourceId = resourceId }, deadline: DateTime.UtcNow.AddSeconds(5));
        }
        catch (RpcException ex) when (ex.StatusCode == Grpc.Core.StatusCode.NotFound)
        {
            await SendAsync(client, Json(new { type = "error", message = "unknown resource id" }));
            return;
        }
        catch (RpcException)
        {
            await SendAsync(client, Json(new { type = "error", message = "inventory service unavailable" }));
            return;
        }

        lock (client.Resources) { client.Resources.Add(resourceId); }
        await SendAsync(client, Json(new { type = "subscribed", resourceId }));
    }

    public async Task NotifyAsync(Guid transactionId, string resourceId, string eventType, int remainingCapacity)
    {
        var payload = Json(new { type = "event", transactionId, resourceId, eventType, remainingCapacity });
        foreach (var client in _clients.Values)
        {
            bool subscribed;
            lock (client.Resources) { subscribed = client.Resources.Contains(resourceId); }
            if (subscribed) await SendAsync(client, payload);
        }
    }

    private static string Json(object o) => JsonSerializer.Serialize(o);

    private static async Task SendAsync(Client client, string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        await client.SendLock.WaitAsync();
        try
        {
            if (client.Socket.State == WebSocketState.Open)
                await client.Socket.SendAsync(new ArraySegment<byte>(bytes), WebSocketMessageType.Text, true, CancellationToken.None);
        }
        catch (Exception) { }
        finally { client.SendLock.Release(); }
    }
}
