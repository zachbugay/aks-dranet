using System.Net;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Text;
using System.Text.Json;
using Azure;
using Azure.Identity;
using Azure.Messaging.ServiceBus;
using DranetDemo;

var tests = new (string Name, Func<Task> Run)[]
{
    ("HTTP transport binds selected source and retains HTTP hostname", BoundHttp),
    ("Missing, ambiguous, or incorrectly addressed NIC fails closed", AddressValidation),
    ("Missing local source cannot fall back", MissingSource),
    ("Network failure classification excludes authentication DNS TLS and cancellation", Classification),
    ("Connection honors caller cancellation", Cancellation),
    ("Configuration failure logs exact result without evidence files", ResultLogging)
};
var failed = 0;
foreach (var (name, run) in tests)
{
    try { await run(); Console.WriteLine($"PASS {name}"); }
    catch (Exception exception) { failed++; Console.WriteLine($"FAIL {name}: {exception.GetType().Name}"); }
}
Console.WriteLine($"{tests.Length - failed}/{tests.Length} passed");
return failed == 0 ? 0 : 1;

static void Assert(bool condition)
{
    if (!condition)
        throw new InvalidOperationException();
}

static void Throws<T>(Action action) where T : Exception
{
    try { action(); }
    catch (T) { return; }
    throw new InvalidOperationException();
}

static async Task BoundHttp()
{
    using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(10));
    var listener = new TcpListener(IPAddress.Loopback, 0);
    listener.Start();
    try
    {
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        var source = IPAddress.Parse("127.0.0.2");
        using var handler = BoundSocketTransport.CreateHandler(source);
        Assert(!handler.UseProxy && !handler.AllowAutoRedirect);
        using var client = new HttpClient(handler);
        var request = client.GetStringAsync($"http://localhost:{port}/", deadline.Token);
        using var connection = await listener.AcceptTcpClientAsync(deadline.Token);
        Assert(((IPEndPoint)connection.Client.RemoteEndPoint!).Address.Equals(source));
        Assert(NetworkSelection.ConnectionSource(IPAddress.Loopback, port).Equals(source));
        using var reader = new StreamReader(connection.GetStream(), Encoding.ASCII, leaveOpen: true);
        var lines = new List<string>();
        while (await reader.ReadLineAsync(deadline.Token) is { Length: > 0 } line)
            lines.Add(line);
        Assert(lines.Any(l => l.Equals($"Host: localhost:{port}", StringComparison.OrdinalIgnoreCase)));
        await connection.GetStream().WriteAsync(
            Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"),
            deadline.Token);
        Assert(await request == "ok");
    }
    finally { listener.Stop(); }
}

static Task AddressValidation()
{
    LocalAddress[] addresses =
    [
        new("primary", IPAddress.Parse("10.40.1.10")),
        new("secondary", IPAddress.Parse("10.40.3.10"))
    ];
    var selection = NetworkSelection.Validate("10.40.1.10", "10.40.3.0/24", addresses);
    Assert(selection.Primary.Equals(addresses[0].Address));
    Assert(selection.Secondary.Equals(addresses[1].Address));
    Throws<ConfigurationException>(() =>
        NetworkSelection.Validate("10.40.1.11", "10.40.3.0/24", addresses));
    Throws<ConfigurationException>(() =>
        NetworkSelection.Validate("10.40.1.10", "10.40.3.0/24", addresses[..1]));
    Throws<ConfigurationException>(() =>
        NetworkSelection.Validate("10.40.1.10", "10.40.3.0/24",
            [.. addresses, new("third", IPAddress.Parse("10.40.3.20"))]));
    Throws<ConfigurationException>(() =>
        NetworkSelection.Validate("10.40.1.10", "10.40.3.0/24",
            [addresses[0], new("primary", addresses[1].Address)]));
    Throws<ConfigurationException>(() =>
        NetworkSelection.Validate("10.40.1.10", "10.40.3.10/24", addresses));
    Throws<ConfigurationException>(() =>
        NetworkSelection.Validate("10.40.3.10", "10.40.3.0/24", addresses));
    return Task.CompletedTask;
}

static async Task MissingSource()
{
    try
    {
        using var stream = await BoundSocketTransport.ConnectAsync(
            new DnsEndPoint("127.0.0.1", 1), IPAddress.Parse("192.0.2.254"),
            TimeSpan.FromSeconds(1), null, CancellationToken.None);
    }
    catch (SocketException exception)
    {
        Assert(!FailureClassifier.IsExpectedNetworkFailure(exception, false, CancellationToken.None));
        return;
    }
    throw new InvalidOperationException();
}

static Task Classification()
{
    var timeout = new SocketException((int)SocketError.TimedOut);
    Assert(FailureClassifier.IsExpectedNetworkFailure(
        new AuthenticationFailedException("safe test", new HttpRequestException("safe test", timeout)),
        false, CancellationToken.None));
    Assert(FailureClassifier.IsExpectedNetworkFailure(new ConnectTimeoutException(), false, CancellationToken.None));
    Assert(!FailureClassifier.IsExpectedNetworkFailure(new TimeoutException(), false, CancellationToken.None));
    Assert(FailureClassifier.IsExpectedNetworkFailure(
        new ServiceBusException("safe test", ServiceBusFailureReason.ServiceTimeout),
        true, CancellationToken.None));
    Assert(FailureClassifier.IsExpectedNetworkFailure(
        new ServiceBusException(true, "safe test", null, ServiceBusFailureReason.ServiceCommunicationProblem, timeout),
        true, CancellationToken.None));
    Assert(!FailureClassifier.IsExpectedNetworkFailure(
        new ServiceBusException("safe test", ServiceBusFailureReason.ServiceCommunicationProblem),
        true, CancellationToken.None));
    foreach (var exception in new Exception[]
    {
        new AuthenticationFailedException("invalid federation"),
        new AuthenticationFailedException("safe test", new RequestFailedException(401, "safe test")),
        new RequestFailedException(403, "safe test", "Forbidden", timeout),
        new HttpRequestException(HttpRequestError.NameResolutionError, "safe test", timeout),
        new HttpRequestException(HttpRequestError.SecureConnectionError, "safe test", timeout),
        new HttpRequestException(HttpRequestError.UserAuthenticationError, "safe test", timeout),
        new AuthenticationException("safe test", timeout),
        new SocketException((int)SocketError.HostNotFound),
        new SocketException((int)SocketError.AddressNotAvailable),
        new OperationCanceledException(),
        new UnauthorizedAccessException("safe test", timeout),
        new ServiceBusException(false, "safe test", null, ServiceBusFailureReason.MessagingEntityNotFound, timeout),
        new ServiceBusException(false, "safe test", null, ServiceBusFailureReason.ServiceCommunicationProblem,
            new AuthenticationException("safe test", timeout)),
        new AggregateException(timeout, new AuthenticationException()),
        new HttpRequestException("safe test", timeout, HttpStatusCode.Unauthorized)
    })
    {
        Assert(!FailureClassifier.IsExpectedNetworkFailure(exception, false, CancellationToken.None));
        Assert(!FailureClassifier.IsExpectedNetworkFailure(exception, true, CancellationToken.None));
    }
    using var canceled = new CancellationTokenSource();
    canceled.Cancel();
    Assert(!FailureClassifier.IsExpectedNetworkFailure(timeout, true, canceled.Token));
    return Task.CompletedTask;
}

static async Task Cancellation()
{
    using var canceled = new CancellationTokenSource();
    canceled.Cancel();
    try
    {
        using var stream = await BoundSocketTransport.ConnectAsync(
            new DnsEndPoint("127.0.0.1", 1), IPAddress.Loopback, TimeSpan.FromSeconds(1), null, canceled.Token);
    }
    catch (OperationCanceledException) { return; }
    throw new InvalidOperationException();
}

static async Task ResultLogging()
{
    var oldScenario = Environment.GetEnvironmentVariable("DEMO_SCENARIO");
    var oldConnectionString = Environment.GetEnvironmentVariable("APPLICATIONINSIGHTS_CONNECTION_STRING");
    var oldOutput = Console.Out;
    using var output = new StringWriter();
    try
    {
        Environment.SetEnvironmentVariable("APPLICATIONINSIGHTS_CONNECTION_STRING", null);
        Environment.SetEnvironmentVariable("DEMO_SCENARIO", "invalid");
        Console.SetOut(output);
        Assert(await DranetDemo.Program.Main() == 1);
        var resultLines = output.ToString().Split(Environment.NewLine, StringSplitOptions.RemoveEmptyEntries)
            .Where(l => l.StartsWith("DEMO_RESULT=", StringComparison.Ordinal)).ToArray();
        Assert(resultLines.Length == 1);
        var json = resultLines[0]["DEMO_RESULT=".Length..];
        using var result = JsonDocument.Parse(json);
        Assert(result.RootElement.EnumerateObject().Select(p => p.Name).SequenceEqual(
            ["scenario", "passed", "stage", "category", "messageId"]));
        Assert(!result.RootElement.GetProperty("passed").GetBoolean());
        Assert(result.RootElement.GetProperty("category").GetString() == "configuration");
    }
    finally
    {
        Console.SetOut(oldOutput);
        Environment.SetEnvironmentVariable("DEMO_SCENARIO", oldScenario);
        Environment.SetEnvironmentVariable("APPLICATIONINSIGHTS_CONNECTION_STRING", oldConnectionString);
    }
}
