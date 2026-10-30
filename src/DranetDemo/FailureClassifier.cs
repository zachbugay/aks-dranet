using System.Net.Http;
using System.Net.Sockets;
using System.Security.Authentication;
using Azure;
using Azure.Messaging.ServiceBus;

namespace DranetDemo;

public static class FailureClassifier
{
    public static bool IsExpectedNetworkFailure(Exception exception, bool messaging, CancellationToken cancellationToken)
    {
        if (cancellationToken.IsCancellationRequested)
            return false;
        var causes = Flatten(exception).ToArray();
        if (causes.Any(e => e is AuthenticationException or UnauthorizedAccessException or
                ConfigurationException or OperationCanceledException ||
            e is RequestFailedException { Status: > 0 } ||
            e is HttpRequestException { StatusCode: not null } ||
            e is HttpRequestException { HttpRequestError: HttpRequestError.NameResolutionError or
                HttpRequestError.SecureConnectionError or HttpRequestError.UserAuthenticationError } ||
            e is SocketException { SocketErrorCode: SocketError.HostNotFound or SocketError.NoData or
                SocketError.TryAgain or SocketError.NoRecovery or SocketError.AddressNotAvailable or
                SocketError.AccessDenied } ||
            e is ServiceBusException { Reason: not (ServiceBusFailureReason.ServiceTimeout or
                ServiceBusFailureReason.ServiceCommunicationProblem) }))
            return false;

        if (causes.Any(e => e is ConnectTimeoutException ||
            e is SocketException { SocketErrorCode: SocketError.TimedOut or SocketError.NetworkUnreachable or
                SocketError.HostUnreachable }))
            return true;

        // The SDK can discard the inner socket timeout. Route/capture/policy evidence is
        // still required by the external verifier; this result alone is not network proof.
        return messaging && causes.Any(e => e is ServiceBusException
            { Reason: ServiceBusFailureReason.ServiceTimeout });
    }

    private static IEnumerable<Exception> Flatten(Exception exception)
    {
        yield return exception;
        if (exception is AggregateException aggregate)
        {
            foreach (var inner in aggregate.InnerExceptions)
                foreach (var cause in Flatten(inner))
                    yield return cause;
        }
        else if (exception.InnerException is { } inner)
        {
            foreach (var cause in Flatten(inner))
                yield return cause;
        }
    }
}
