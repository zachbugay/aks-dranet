using System.Diagnostics;
using Microsoft.Extensions.Logging;
using OpenTelemetry;

namespace DranetDemo;

internal sealed class SpanLoggingProcessor(
    ILogger<SpanLoggingProcessor> logger) : BaseProcessor<Activity>
{
    public override void OnStart(Activity activity)
    {
        logger.LogInformation("Start: {operation}", activity.DisplayName);
    }

    public override void OnEnd(Activity activity)
    {
        logger.LogInformation(
            "Stop: {operation}; duration={duration}; status={status}",
            activity.DisplayName, activity.Duration, activity.Status);
    }
}
