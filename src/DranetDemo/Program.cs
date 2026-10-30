using System.Net;
using System.Text.Json;
using Azure.Core;
using Azure.Core.Pipeline;
using Azure.Identity;
using Azure.Messaging.ServiceBus;
using Azure.Monitor.OpenTelemetry.Exporter;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using OpenTelemetry.Logs;
using OpenTelemetry.Resources;

namespace DranetDemo;

public sealed record DemoResult(
    string scenario, bool passed, string stage, string category, string? messageId);

public static class Program
{
    private const string Scope = "https://servicebus.azure.net/.default";
    private const string DemoMessagePrefix = "dranet-demo-";

    public static async Task<int> Main()
    {
        var scenario = Environment.GetEnvironmentVariable("DEMO_SCENARIO") ?? "invalid";
        if (scenario is not ("success" or "wrong-auth"))
            scenario = "invalid";
        var runId = Guid.NewGuid().ToString("N");
        using var services = new ServiceCollection().AddLogging(builder => builder.AddOpenTelemetry(logging =>
        {
            logging.IncludeFormattedMessage = true;
            logging.IncludeScopes = true;
            logging.SetResourceBuilder(ResourceBuilder.CreateDefault()
                .AddService("dranet-demo", serviceInstanceId: Environment.MachineName));
            if (Environment.GetEnvironmentVariable("APPLICATIONINSIGHTS_CONNECTION_STRING") is { Length: > 0 } connectionString)
                logging.AddAzureMonitorLogExporter(options =>
                {
                    options.ConnectionString = connectionString;
                    options.DisableOfflineStorage = true;
                    options.EnableTraceBasedLogsSampler = false;
                    options.Retry.MaxRetries = 0;
                    options.Retry.NetworkTimeout = TimeSpan.FromSeconds(10);
                });
        })).BuildServiceProvider();
        var logger = services.GetRequiredService<ILoggerFactory>().CreateLogger("DranetDemo");
        using var scope = logger.BeginScope(new Dictionary<string, object>
        {
            ["scenario"] = scenario,
            ["runId"] = runId
        });
        void Log<T>(T value)
        {
            var json = JsonSerializer.Serialize(value);
            Console.WriteLine(json);
            logger.LogInformation("{event}", json);
        }
        Log(new { scenario, runId, stage = "startup" });
        var stage = "configuration";
        string? messageId = null;
        DemoResult result;
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(150));
        ServiceBusClient? client = null;
        ServiceBusSender? sender = null;
        ServiceBusReceiver? receiver = null;
        try
        {
            if (scenario == "invalid")
                throw new ConfigurationException();
            var host = Required("SERVICEBUS_NAMESPACE");
            if (Uri.CheckHostName(host) != UriHostNameType.Dns ||
                !host.EndsWith(".servicebus.windows.net", StringComparison.OrdinalIgnoreCase) ||
                host.Contains('/') || host.Length > 253)
                throw new ConfigurationException();
            var queue = Required("SERVICEBUS_QUEUE");
            if (queue.Length > 260 || queue.Any(char.IsControl))
                throw new ConfigurationException();
            var privateEndpoint = NetworkSelection.ParseAddress(Required("PRIVATE_ENDPOINT_IP"));
            var network = NetworkSelection.Discover(Required("POD_IP"),
                Environment.GetEnvironmentVariable("SECONDARY_SUBNET_CIDR") ?? "10.40.3.0/24");
            var source = scenario == "wrong-auth" ? network.Primary : network.Secondary;
            Required("AZURE_TENANT_ID");
            Required("AZURE_CLIENT_ID");
            if (!File.Exists(Required("AZURE_FEDERATED_TOKEN_FILE")))
                throw new ConfigurationException();
            var authority = Environment.GetEnvironmentVariable("AZURE_AUTHORITY_HOST");
            if (authority is not null &&
                (!Uri.TryCreate(authority, UriKind.Absolute, out var authorityUri) ||
                 authorityUri != new Uri("https://login.microsoftonline.com/")))
                throw new ConfigurationException();
            Log(new
            {
                scenario,
                stage,
                primaryIp = network.Primary.ToString(),
                secondaryIp = network.Secondary.ToString(),
                source = source.ToString(),
                authority = "login.microsoftonline.com",
                serviceBusHost = host,
                privateEndpoint = privateEndpoint.ToString(),
                outcome = "validated"
            });

            using var handler = BoundSocketTransport.CreateHandler(source, (remoteHost, local, remote) =>
                Log(new { scenario, stage = "authentication-connect", host = remoteHost, source = local, remote }));
            using var http = new HttpClient(handler)
            {
                Timeout = TimeSpan.FromSeconds(40),
                DefaultRequestVersion = HttpVersion.Version11,
                DefaultVersionPolicy = HttpVersionPolicy.RequestVersionExact
            };
            using var transport = new HttpClientTransport(http);
            var options = new WorkloadIdentityCredentialOptions
            {
                TenantId = Required("AZURE_TENANT_ID"),
                ClientId = Required("AZURE_CLIENT_ID"),
                TokenFilePath = Required("AZURE_FEDERATED_TOKEN_FILE"),
                AuthorityHost = new Uri("https://login.microsoftonline.com/"),
                Transport = transport
            };
            options.Retry.MaxRetries = 0;
            options.Retry.NetworkTimeout = TimeSpan.FromSeconds(35);
            options.Diagnostics.IsLoggingEnabled = false;
            options.Diagnostics.IsLoggingContentEnabled = false;
            var credential = new WorkloadIdentityCredential(options);
            stage = "authentication";
            Log(new { scenario, stage, outcome = "starting" });
            var token = await credential.GetTokenAsync(new TokenRequestContext([Scope]), deadline.Token)
                .AsTask().WaitAsync(TimeSpan.FromSeconds(45), deadline.Token);
            Log(new { scenario, stage, outcome = "token-acquired", expiresOn = token.ExpiresOn });
            if (scenario == "wrong-auth")
            {
                result = new(scenario, false, stage, "unexpected-success", null);
            }
            else
            {
                stage = "messaging-configuration";
                var resolved = await Dns.GetHostAddressesAsync(host, deadline.Token);
                if (resolved.Length == 0 || resolved.Any(a => !a.Equals(privateEndpoint)))
                    throw new ConfigurationException();
                Log(new
                {
                    scenario,
                    stage,
                    host,
                    remote = $"{privateEndpoint}:5671",
                    expectedSource = network.Primary.ToString()
                });
                var serviceBusOptions = new ServiceBusClientOptions
                {
                    TransportType = ServiceBusTransportType.AmqpTcp,
                    RetryOptions = new ServiceBusRetryOptions
                    {
                        MaxRetries = 0,
                        TryTimeout = TimeSpan.FromSeconds(25)
                    }
                };
                client = new ServiceBusClient(host, credential, serviceBusOptions);
                sender = client.CreateSender(queue);
                messageId = DemoMessagePrefix + Guid.NewGuid().ToString("N");
                var message = new ServiceBusMessage("DRANET path demonstration")
                {
                    MessageId = messageId,
                    TimeToLive = TimeSpan.FromMinutes(5),
                    Subject = "dranet-demo"
                };
                stage = "messaging-send";
                Log(new { scenario, stage, messageId, outcome = "starting" });
                await sender.SendMessageAsync(message, deadline.Token).WaitAsync(deadline.Token);
                var messagingSource = NetworkSelection.ConnectionSource(privateEndpoint, 5671);
                Log(new
                {
                    scenario,
                    stage = "messaging-connect",
                    host,
                    remote = $"{privateEndpoint}:5671",
                    source = messagingSource.ToString(),
                    outcome = "connected"
                });
                if (!messagingSource.Equals(network.Primary))
                    throw new ConfigurationException();
                stage = "messaging-receive";
                receiver = client.CreateReceiver(queue, new ServiceBusReceiverOptions
                {
                    ReceiveMode = ServiceBusReceiveMode.PeekLock,
                    PrefetchCount = 0
                });
                var matched = false;
                for (var scan = 0; scan < 32 && !matched; scan++)
                {
                    var received = await receiver.ReceiveMessageAsync(TimeSpan.FromSeconds(3), deadline.Token)
                        .WaitAsync(deadline.Token);
                    if (received is null)
                        continue;
                    if (received.MessageId == messageId)
                    {
                        await receiver.CompleteMessageAsync(received, deadline.Token).WaitAsync(deadline.Token);
                        matched = true;
                    }
                    else if (received.Subject == "dranet-demo" &&
                             received.MessageId.StartsWith(DemoMessagePrefix, StringComparison.Ordinal))
                    {
                        await receiver.CompleteMessageAsync(received, deadline.Token).WaitAsync(deadline.Token);
                    }
                    else
                    {
                        await receiver.AbandonMessageAsync(received, cancellationToken: deadline.Token)
                            .WaitAsync(deadline.Token);
                        throw new ConfigurationException();
                    }
                }
                result = matched
                    ? new(scenario, true, "completed", "success", messageId)
                    : new(scenario, false, stage, "unexpected-failure", messageId);
            }
        }
        catch (Exception exception)
        {
            Log(new { scenario, stage, outcome = "failed", error = exception.GetType().Name });
            var expectedStage = scenario == "wrong-auth" && stage == "authentication";
            var expected = expectedStage && FailureClassifier.IsExpectedNetworkFailure(
                exception, false, deadline.Token);
            var configuration = stage == "configuration" || exception is ConfigurationException;
            result = new(scenario, expected, stage,
                expected ? "network-block" : configuration ? "configuration" : "unexpected-failure", messageId);
        }
        finally
        {
            // SDK close operations have no CancellationToken overload; do not let cleanup
            // consume the pod's deadline if a network path is intentionally unavailable.
            foreach (var disposable in new IAsyncDisposable?[] { receiver, sender, client })
            {
                if (disposable is null)
                    continue;
                try { await disposable.DisposeAsync().AsTask().WaitAsync(TimeSpan.FromSeconds(2)); }
                catch { Log(new { scenario, stage = "cleanup", outcome = "close-incomplete" }); }
            }
        }

        var resultJson = JsonSerializer.Serialize(result);
        Console.WriteLine("DEMO_RESULT=" + resultJson);
        logger.Log(result.passed ? LogLevel.Information : LogLevel.Error, "DEMO_RESULT={result}", resultJson);
        // Jobs exit immediately; send the final batch before their pod is removed.
        if (!services.GetRequiredService<LoggerProvider>().ForceFlush(15000))
            Console.WriteLine("TELEMETRY_FLUSH_FAILED");
        return result.passed ? 0 : 1;
    }

    private static string Required(string name)
    {
        var value = Environment.GetEnvironmentVariable(name);
        return string.IsNullOrWhiteSpace(value) || value.Any(char.IsControl)
            ? throw new ConfigurationException()
            : value;
    }
}
