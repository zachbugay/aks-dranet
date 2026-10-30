using Azure.Monitor.OpenTelemetry.Exporter;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using OpenTelemetry.Logs;
using OpenTelemetry.Resources;

namespace DranetDemo;

public static class Program
{
    public static async Task<int> Main()
    {
        var builder = Host.CreateApplicationBuilder();
        builder.Logging.ClearProviders();
        builder.Logging.AddJsonConsole(options => options.IncludeScopes = true);
        builder.Logging.AddOpenTelemetry(logging =>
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
        });
        builder.Services.AddSingleton<DemoSettings>();
        builder.Services.AddTransient<DemoRunner>();

        using var host = builder.Build();
        var exitCode = await host.Services.GetRequiredService<DemoRunner>().RunAsync();
        // Jobs exit immediately; send the final batch before their pod is removed.
        if (!host.Services.GetRequiredService<LoggerProvider>().ForceFlush(15000))
            host.Services.GetRequiredService<ILogger<DemoRunner>>().LogWarning("Application Insights flush failed");
        return exitCode;
    }
}
