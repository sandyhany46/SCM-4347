using Grpc.Core;

namespace InventoryService.Services;

public class InventoryStore
{
    private sealed class Res { public int Capacity; public int Available; public int MinRetained; }
    private sealed class Rsv { public string ResourceId = ""; public int Quantity; public bool Active = true; }

    private readonly object _lock = new();
    private Dictionary<string, Res> _resources = new();
    private Dictionary<string, Rsv> _reservations = new();

    public InventoryStore() { Reset(); }

    public int Reset()
    {
        lock (_lock)
        {
            _resources = new Dictionary<string, Res>
            {
                ["4347-R1"] = new Res { Capacity = 4367, Available = 4367, MinRetained = 2 },
                ["4347-R2"] = new Res { Capacity = 4372, Available = 4372, MinRetained = 0 },
                ["4347-R3"] = new Res { Capacity = 4377, Available = 4377, MinRetained = 0 }
            };
            _reservations = new Dictionary<string, Rsv>();
            return _resources.Count;
        }
    }

    public (string id, int capacity, int available, int minRetained) Get(string resourceId)
    {
        lock (_lock)
        {
            var r = Find(resourceId);
            return (resourceId, r.Capacity, r.Available, r.MinRetained);
        }
    }

    public (string resourceId, int quantity, int remaining) Reserve(string reservationId, string resourceId, int quantity)
    {
        if (string.IsNullOrWhiteSpace(reservationId))
            throw new RpcException(new Status(StatusCode.InvalidArgument, "reservation_id is required"));
        if (quantity <= 0)
            throw new RpcException(new Status(StatusCode.InvalidArgument, "quantity must be greater than 0"));
        lock (_lock)
        {
            var r = Find(resourceId);
            if (_reservations.ContainsKey(reservationId))
                throw new RpcException(new Status(StatusCode.AlreadyExists, "reservation already exists"));
            if (r.Available - quantity < r.MinRetained)
                throw new RpcException(new Status(StatusCode.FailedPrecondition, "insufficient capacity (minimum retained units rule)"));
            r.Available -= quantity;
            _reservations[reservationId] = new Rsv { ResourceId = resourceId, Quantity = quantity };
            return (resourceId, quantity, r.Available);
        }
    }

    public (string resourceId, int quantity, int remaining) Adjust(string reservationId, int newQuantity)
    {
        if (newQuantity <= 0)
            throw new RpcException(new Status(StatusCode.InvalidArgument, "new_quantity must be greater than 0"));
        lock (_lock)
        {
            var rsv = FindReservation(reservationId);
            var r = Find(rsv.ResourceId);
            int delta = newQuantity - rsv.Quantity;
            if (r.Available - delta < r.MinRetained)
                throw new RpcException(new Status(StatusCode.FailedPrecondition, "insufficient capacity (minimum retained units rule)"));
            r.Available -= delta;
            rsv.Quantity = newQuantity;
            return (rsv.ResourceId, newQuantity, r.Available);
        }
    }

    public (string resourceId, int quantity, int remaining) Release(string reservationId)
    {
        lock (_lock)
        {
            var rsv = FindReservation(reservationId);
            var r = Find(rsv.ResourceId);
            r.Available += rsv.Quantity;
            rsv.Active = false;
            return (rsv.ResourceId, rsv.Quantity, r.Available);
        }
    }

    private Res Find(string resourceId)
    {
        if (string.IsNullOrWhiteSpace(resourceId) || !_resources.TryGetValue(resourceId, out var r))
            throw new RpcException(new Status(StatusCode.NotFound, "unknown resource id"));
        return r;
    }

    private Rsv FindReservation(string reservationId)
    {
        if (string.IsNullOrWhiteSpace(reservationId) || !_reservations.TryGetValue(reservationId, out var rsv))
            throw new RpcException(new Status(StatusCode.NotFound, "unknown reservation id"));
        if (!rsv.Active)
            throw new RpcException(new Status(StatusCode.FailedPrecondition, "reservation already released"));
        return rsv;
    }
}
