using Azure.Core;
using Azure.Identity;
using Azure.Messaging.ServiceBus;
using Microsoft.Extensions.Logging;

namespace DranetDemo;

internal sealed class DemoRunner(
    DemoSettings settings, ILogger<DemoRunner> logger)
{
    private const string Scope = "https://servicebus.azure.net/.default";

    public async Task<int> RunAsync()
    {
        var runId = Guid.NewGuid().ToString("N");
        using var scope = logger.BeginScope(new Dictionary<string, object>
        {
            ["runId"] = runId
        });
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(150));
        try
        {
            var options = new WorkloadIdentityCredentialOptions
            {
                AuthorityHost = new Uri("https://login.microsoftonline.com/")
            };
            
            options.Retry.MaxRetries = 0;
            options.Retry.NetworkTimeout = TimeSpan.FromSeconds(35);
            options.Diagnostics.IsLoggingEnabled = true;
            options.Diagnostics.IsLoggingContentEnabled = true;
            var credential = new WorkloadIdentityCredential(options);
            var token = await credential.GetTokenAsync(new TokenRequestContext([Scope]), deadline.Token);
            
            logger.LogInformation("authentication: token acquired from {host}; expires={expiresOn}",
                "login.microsoftonline.com", token.ExpiresOn);
            
            var serviceBusOptions = new ServiceBusClientOptions
            {
                TransportType = ServiceBusTransportType.AmqpTcp,
                RetryOptions = new ServiceBusRetryOptions
                {
                    MaxRetries = 0,
                    TryTimeout = TimeSpan.FromSeconds(25)
                }
            };

            await using var client = new ServiceBusClient(settings.ServiceBusNamespace, credential, serviceBusOptions);
            await using var sender = client.CreateSender(settings.QueueName);
            
            var message = new ServiceBusMessage("DRANET path demonstration")
            {
                TimeToLive = TimeSpan.FromMinutes(5),
                Subject = "dranet-demo"
            };

            await sender.SendMessageAsync(message, deadline.Token);
            logger.LogInformation("messaging: sent demo message to {host}", settings.ServiceBusNamespace);
        }
        catch (Exception exception)
        {
            logger.LogError(exception, "DEMO_RESULT failed");
            return 1;
        }

        logger.LogInformation("DEMO_RESULT success");
        return 0;
    }
}
