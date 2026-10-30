using System.Net;
using System.Net.Sockets;

namespace DranetDemo;

public sealed class ConnectTimeoutException : TimeoutException;

public static class BoundSocketTransport
{
    public static SocketsHttpHandler CreateHandler(IPAddress source, Action<string, string, string>? log = null) =>
        new()
        {
            UseProxy = false,
            AllowAutoRedirect = false,
            ConnectCallback = (context, cancellationToken) =>
                ConnectAsync(context.DnsEndPoint, source, TimeSpan.FromSeconds(12), log, cancellationToken)
        };

    public static async ValueTask<Stream> ConnectAsync(
        DnsEndPoint endpoint, IPAddress source, TimeSpan timeout,
        Action<string, string, string>? log, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        // Resolve first: a DNS timeout must never be reported as a blocked TCP connection.
        var addresses = await Dns.GetHostAddressesAsync(
            endpoint.Host, AddressFamily.InterNetwork, cancellationToken);
        if (addresses.Length == 0)
            throw new SocketException((int)SocketError.HostNotFound);
        Exception? lastFailure = null;
        using var connectDeadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        connectDeadline.CancelAfter(timeout);
        foreach (var address in addresses.Distinct())
        {
            var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
            try
            {
                socket.Bind(new IPEndPoint(source, 0));
                log?.Invoke(endpoint.Host, source.ToString(), $"{address}:{endpoint.Port}");
                await socket.ConnectAsync(new IPEndPoint(address, endpoint.Port), connectDeadline.Token);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested &&
                                                    connectDeadline.IsCancellationRequested)
            {
                socket.Dispose();
                throw new ConnectTimeoutException();
            }
            catch (SocketException exception)
            {
                socket.Dispose();
                lastFailure = exception;
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        }
        throw lastFailure ?? new SocketException((int)SocketError.HostUnreachable);
    }
}
