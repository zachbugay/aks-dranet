using System.Diagnostics.Tracing;
using Azure.Core.Diagnostics;
using Azure.Monitor.OpenTelemetry.Exporter;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using OpenTelemetry;
using OpenTelemetry.Logs;
using OpenTelemetry.Metrics;
using OpenTelemetry.Resources;
using OpenTelemetry.Trace;

namespace DranetDemo;

public static class Program
{
    public static async Task<int> Main()
    {
        AppContext.SetSwitch("Azure.Experimental.EnableActivitySource", true);
        var builder = Host.CreateApplicationBuilder();
        builder.Logging.ClearProviders();
        builder.Logging.AddFilter("Azure-", LogLevel.Trace);
        builder.Logging.AddJsonConsole(options => options.IncludeScopes = true);
        builder.Logging.AddOpenTelemetry(logging =>
        {
            logging.IncludeFormattedMessage = true;
            logging.IncludeScopes = true;
        });
        builder.Services.AddSingleton<DemoSettings>();
        builder.Services.AddTransient<DemoRunner>();
        var telemetry = builder.Services.AddOpenTelemetry()
            .ConfigureResource(resource => resource
                .AddService("dranet-demo", serviceInstanceId: Environment.MachineName))
            .WithTracing(tracing => tracing
                .AddHttpClientInstrumentation()
                .AddSource(DemoRunner.ActivitySource.Name, "Azure.Messaging.ServiceBus")
                .AddProcessor<SpanLoggingProcessor>())
            .WithMetrics(metrics => metrics
                .AddHttpClientInstrumentation()
                .AddProcessInstrumentation()
                .AddRuntimeInstrumentation());
        if (Environment.GetEnvironmentVariable("APPLICATIONINSIGHTS_CONNECTION_STRING") is { Length: > 0 } connectionString)
            telemetry.UseAzureMonitorExporter(options =>
            {
                options.ConnectionString = connectionString;
                options.DisableOfflineStorage = true;
                options.EnableTraceBasedLogsSampler = false;
                options.TracesPerSecond = null;
                options.SamplingRatio = 1;
                options.Retry.MaxRetries = 0;
                options.Retry.NetworkTimeout = TimeSpan.FromSeconds(10);
            });

        using var host = builder.Build();
        await host.StartAsync();
        var loggerFactory = host.Services.GetRequiredService<ILoggerFactory>();
        using var sdkListener = new AzureEventSourceListener((args, message) =>
        {
            if (args.EventSource.Name is "Azure-Core" or "Azure-Identity" or "Azure-Messaging-ServiceBus")
                loggerFactory.CreateLogger(args.EventSource.Name).Log(args.Level switch
                {
                    EventLevel.Critical => LogLevel.Critical,
                    EventLevel.Error => LogLevel.Error,
                    EventLevel.Warning => LogLevel.Warning,
                    EventLevel.Informational => LogLevel.Information,
                    EventLevel.LogAlways => LogLevel.Information,
                    _ => LogLevel.Trace
                }, new EventId(args.EventId, args.EventName), "{Message}", message);
        }, EventLevel.Verbose);
        var lifetime = host.Services.GetRequiredService<IHostApplicationLifetime>();
        var exitCode = await host.Services.GetRequiredService<DemoRunner>().RunAsync(lifetime.ApplicationStopping);
        await host.StopAsync();
        var logger = host.Services.GetRequiredService<ILogger<DemoRunner>>();
        // Flush the final telemetry batch during shutdown.
        if (!host.Services.GetRequiredService<TracerProvider>().ForceFlush(15000))
            logger.LogWarning("Application Insights trace flush failed");
        if (!host.Services.GetRequiredService<MeterProvider>().ForceFlush(15000))
            logger.LogWarning("Application Insights metric flush failed");
        if (!host.Services.GetRequiredService<LoggerProvider>().ForceFlush(15000))
            logger.LogWarning("Application Insights log flush failed");
        return exitCode;
    }
}
