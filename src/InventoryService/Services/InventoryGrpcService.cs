using Grpc.Core;
using InventoryService.Grpc;

namespace InventoryService.Services;

public class InventoryGrpcService : InventoryApi.InventoryApiBase
{
    private readonly InventoryStore _store;
    public InventoryGrpcService(InventoryStore store) { _store = store; }

    public override Task<AvailabilityReply> GetAvailability(AvailabilityRequest request, ServerCallContext context)
    {
        var r = _store.Get(request.ResourceId);
        return Task.FromResult(new AvailabilityReply
        {
            ResourceId = r.id, Capacity = r.capacity, Available = r.available, MinRetained = r.minRetained
        });
    }

    public override Task<ChangeReply> Reserve(ReserveRequest request, ServerCallContext context)
    {
        var r = _store.Reserve(request.ReservationId, request.ResourceId, request.Quantity);
        return Task.FromResult(new ChangeReply { ReservationId = request.ReservationId, ResourceId = r.resourceId, Quantity = r.quantity, Remaining = r.remaining });
    }

    public override Task<ChangeReply> Adjust(AdjustRequest request, ServerCallContext context)
    {
        var r = _store.Adjust(request.ReservationId, request.NewQuantity);
        return Task.FromResult(new ChangeReply { ReservationId = request.ReservationId, ResourceId = r.resourceId, Quantity = r.quantity, Remaining = r.remaining });
    }

    public override Task<ChangeReply> Release(ReleaseRequest request, ServerCallContext context)
    {
        var r = _store.Release(request.ReservationId);
        return Task.FromResult(new ChangeReply { ReservationId = request.ReservationId, ResourceId = r.resourceId, Quantity = r.quantity, Remaining = r.remaining });
    }

    public override Task<ResetReply> Reset(ResetRequest request, ServerCallContext context)
    {
        return Task.FromResult(new ResetReply { Resources = _store.Reset() });
    }
}
