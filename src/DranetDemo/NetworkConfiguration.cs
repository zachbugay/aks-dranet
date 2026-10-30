using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace DranetDemo;

public sealed class ConfigurationException : Exception;

public sealed record LocalAddress(string InterfaceId, IPAddress Address);

public sealed record NetworkSelection(IPAddress Primary, IPAddress Secondary)
{
    public static NetworkSelection Discover(string primaryText, string subnet)
    {
        var addresses = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                        n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
            .SelectMany(n => n.GetIPProperties().UnicastAddresses
                .Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork)
                .Select(a => new LocalAddress(n.Id, a.Address)))
            .ToArray();
        return Validate(primaryText, subnet, addresses);
    }

    public static NetworkSelection Validate(
        string primaryText, string subnet, IReadOnlyList<LocalAddress> addresses)
    {
        var primary = ParseAddress(primaryText);
        var parts = subnet.Split('/');
        if (parts.Length != 2 || !int.TryParse(parts[1], out var prefix) || prefix is < 1 or > 30)
            throw new ConfigurationException();
        var network = ParseAddress(parts[0]);
        var mask = uint.MaxValue << (32 - prefix);
        static uint Value(IPAddress address) =>
            System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(address.GetAddressBytes());
        var networkValue = Value(network);
        if ((networkValue & mask) != networkValue)
            throw new ConfigurationException();
        bool InSubnet(IPAddress address) => address.AddressFamily == AddressFamily.InterNetwork &&
            (Value(address) & mask) == networkValue;

        var primaryMatches = addresses.Where(a => a.Address.Equals(primary)).ToArray();
        var secondaryMatches = addresses.Where(a => InSubnet(a.Address)).ToArray();
        if (primaryMatches.Length != 1 || secondaryMatches.Length != 1 ||
            primaryMatches[0].InterfaceId == secondaryMatches[0].InterfaceId ||
            InSubnet(primary))
            throw new ConfigurationException();
        var secondary = ParseAddress(secondaryMatches[0].Address.ToString());
        var secondaryValue = Value(secondary);
        if (secondaryValue == networkValue || secondaryValue == (networkValue | ~mask))
            throw new ConfigurationException();
        return new(primary, secondary);
    }

    public static IPAddress ConnectionSource(IPAddress destination, int port)
    {
        var sources = IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpConnections()
            .Where(c => c.State == TcpState.Established && c.RemoteEndPoint.Port == port &&
                        c.RemoteEndPoint.Address.MapToIPv4().Equals(destination))
            .Select(c => c.LocalEndPoint.Address.MapToIPv4())
            .Distinct().ToArray();
        return sources.Length == 1 ? sources[0] : throw new ConfigurationException();
    }

    public static IPAddress ParseAddress(string value)
    {
        if (!IPAddress.TryParse(value, out var address) ||
            address.AddressFamily != AddressFamily.InterNetwork ||
            IPAddress.IsLoopback(address) || address.Equals(IPAddress.Any) ||
            address.Equals(IPAddress.Broadcast) || address.GetAddressBytes()[0] >= 224)
            throw new ConfigurationException();
        return address;
    }
}
