using System.Runtime.Serialization;
using CoreWCF;
using CoreWCF.Configuration;
using CoreWCF.Description;
using Grpc.Core;
using InventoryService.Grpc;

namespace OrderService;

[ServiceContract(Namespace = "http://scm4347.example/inventory")]
public interface IAvailabilitySoapService
{
    [OperationContract]
    Task<AvailabilityResult> GetAvailability(string resourceId);
}

[DataContract(Namespace = "http://scm4347.example/inventory")]
public class AvailabilityResult
{
    [DataMember] public string ResourceId { get; set; } = "";
    [DataMember] public int Capacity { get; set; }
    [DataMember] public int Available { get; set; }
}

public class AvailabilitySoapService : IAvailabilitySoapService
{
    private readonly InventoryApi.InventoryApiClient _inv;
    public AvailabilitySoapService(InventoryApi.InventoryApiClient inv) { _inv = inv; }

    public async Task<AvailabilityResult> GetAvailability(string resourceId)
    {
        try
        {
            var r = await _inv.GetAvailabilityAsync(
                new AvailabilityRequest { ResourceId = resourceId ?? "" },
                deadline: DateTime.UtcNow.AddSeconds(5));
            return new AvailabilityResult { ResourceId = r.ResourceId, Capacity = r.Capacity, Available = r.Available };
        }
        catch (RpcException ex) when (ex.StatusCode == Grpc.Core.StatusCode.NotFound || ex.StatusCode == Grpc.Core.StatusCode.InvalidArgument)
        {
            throw new FaultException($"Invalid resource ID: {resourceId}", new FaultCode("InvalidResourceId"));
        }
        catch (RpcException)
        {
            throw new FaultException("Inventory service unavailable", new FaultCode("ServiceUnavailable"));
        }
    }
}

public static class SoapSetup
{
    public static void AddSoap(this IServiceCollection services)
    {
        services.AddServiceModelServices();
        services.AddTransient<AvailabilitySoapService>();
        services.AddServiceModelMetadata();
        services.AddSingleton<IServiceBehavior, UseRequestHeadersForMetadataAddressBehavior>();
    }

    public static void UseSoap(this WebApplication app)
    {
        app.UseServiceModel(sb =>
        {
            sb.AddService<AvailabilitySoapService>();
            sb.AddServiceEndpoint<AvailabilitySoapService, IAvailabilitySoapService>(new BasicHttpBinding(), "/soap/availability");
        });
        var mb = app.Services.GetRequiredService<ServiceMetadataBehavior>();
        mb.HttpGetEnabled = true;
    }
}




