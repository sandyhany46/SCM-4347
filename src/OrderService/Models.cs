namespace OrderService;

public record CreateOrderRequest(string? CustomerName, string? ResourceId, int Quantity);
public record UpdateOrderRequest(string? CustomerName, int Quantity);

public class Order
{
    public Guid Id { get; set; }
    public string CustomerName { get; set; } = "";
    public string ResourceId { get; set; } = "";
    public int Quantity { get; set; }
    public string Status { get; set; } = "Active";
    public DateTime CreatedAt { get; set; }
}
