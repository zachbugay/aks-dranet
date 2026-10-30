using Microsoft.Extensions.Configuration;

namespace DranetDemo;

internal sealed class DemoSettings(IConfiguration configuration)
{
    public string ServiceBusNamespace { get; } = configuration["SERVICEBUS_NAMESPACE"]!;

    public string QueueName { get; } = configuration["SERVICEBUS_QUEUE"] ?? "messages";
}
