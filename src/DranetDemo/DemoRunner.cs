using System.Diagnostics;
using Azure.Core;
using Azure.Identity;
using Azure.Messaging.ServiceBus;
using Microsoft.Extensions.Logging;

namespace DranetDemo;

internal sealed class DemoRunner(
    DemoSettings settings, ILogger<DemoRunner> logger)
{
    internal static readonly ActivitySource ActivitySource = new("dranet-demo");
    private const string Scope = "https://servicebus.azure.net/.default";

    public async Task<int> RunAsync(CancellationToken cancellationToken)
    {
        var options = new WorkloadIdentityCredentialOptions();

        options.Retry.MaxRetries = 0;
        options.Retry.NetworkTimeout = TimeSpan.FromSeconds(35);
        options.Diagnostics.IsLoggingEnabled = true;
        options.Diagnostics.IsLoggingContentEnabled = true;

        var credential = new WorkloadIdentityCredential(options);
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
        using var httpClient = new HttpClient { Timeout = TimeSpan.FromSeconds(10) };
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));

        try
        {
            do
            {
                var runId = Guid.NewGuid().ToString("N");
                using var activity = ActivitySource.StartActivity("dranet-demo");
                activity?.SetTag("runId", runId);
                using var scope = logger.BeginScope(new Dictionary<string, object>
                {
                    ["runId"] = runId
                });

                var results = await Task.WhenAll(
                    SendMessageAsync(sender, credential, cancellationToken),
                    LogPublicIpAsync(httpClient, cancellationToken));

                var success = results.All(result => result);
                activity?.SetStatus(success ? ActivityStatusCode.Ok : ActivityStatusCode.Error);
                logger.LogInformation("DEMO_RESULT {result}", success ? "success" : "failed");
            }
            while (await timer.WaitForNextTickAsync(cancellationToken));
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
        }

        return 0;
    }

    private async Task<bool> SendMessageAsync(
        ServiceBusSender sender, TokenCredential credential, CancellationToken cancellationToken)
    {
        using var activity = ActivitySource.StartActivity("servicebus.send", ActivityKind.Producer);
        try
        {
            var token = await credential.GetTokenAsync(new TokenRequestContext([Scope]), cancellationToken);

            logger.LogInformation("authentication: token acquired from {host}; expires={expiresOn}",
                "login.microsoftonline.com", token.ExpiresOn);

            var message = new ServiceBusMessage($"DRANET path demonstration at {DateTimeOffset.UtcNow:O}")
            {
                TimeToLive = TimeSpan.FromMinutes(5),
                Subject = "dranet-demo"
            };

            await sender.SendMessageAsync(message, cancellationToken);
            logger.LogInformation("messaging: sent demo message to {host}", settings.ServiceBusNamespace);
            activity?.SetStatus(ActivityStatusCode.Ok);
            return true;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            activity?.SetStatus(ActivityStatusCode.Error, exception.Message);
            logger.LogError(exception, "messaging: failed");
            return false;
        }
    }

    private async Task<bool> LogPublicIpAsync(HttpClient httpClient, CancellationToken cancellationToken)
    {
        using var activity = ActivitySource.StartActivity("public-ip.get", ActivityKind.Client);
        try
        {
            var publicIp = (await httpClient.GetStringAsync("https://api.ipify.org", cancellationToken)).Trim();
            activity?.SetTag("publicIp", publicIp);
            logger.LogInformation("public-ip: {publicIp}; host={host}", publicIp, "api.ipify.org");
            activity?.SetStatus(ActivityStatusCode.Ok);
            return true;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            activity?.SetStatus(ActivityStatusCode.Error, exception.Message);
            logger.LogError(exception, "public-ip: lookup failed");
            return false;
        }
    }
}
