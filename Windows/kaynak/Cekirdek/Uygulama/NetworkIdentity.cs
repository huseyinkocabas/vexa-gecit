using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Gecit.App;

/// <summary>"Hangi ağdayım?" için kaba bir anahtar: ağ bağdaştırıcısı ve yönlendirici adresi. Kablosuz ağ adı okunmaz.</summary>
public sealed record NetworkIdentity(string? Interface, string? Router, bool HasGlobalIPv6)
{
    public string Key => $"{Interface ?? "?"}|{Router ?? "?"}";

    public static NetworkIdentity Current()
    {
        try
        {
            var local = PrimaryAddress();
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (nic.OperationalStatus != OperationalStatus.Up || nic.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                var ip = nic.GetIPProperties();
                if (local is null || !ip.UnicastAddresses.Any(a => a.Address.Equals(local))) continue;
                var router = ip.GatewayAddresses.Select(g => g.Address).FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork);
                // 2000::/3: yönlendirilebilir IPv6; bağlantı-yerel ve ULA sayılmaz.
                var v6 = ip.UnicastAddresses.Any(a => a.Address.AddressFamily == AddressFamily.InterNetworkV6 && (a.Address.GetAddressBytes()[0] & 0xE0) == 0x20);
                return new NetworkIdentity(nic.Id, router?.ToString(), v6);
            }
        }
        catch (Exception e) when (e is NetworkInformationException or SocketException) { }
        return new NetworkIdentity(null, null, false);
    }

    /// <summary>İnternete çıkan yerel adres. UDP "bağlantısı" paket göndermez, yalnızca yolu seçtirir.</summary>
    private static IPAddress? PrimaryAddress()
    {
        try
        {
            using var s = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
            s.Connect(IPAddress.Parse("1.1.1.1"), 53);
            return (s.LocalEndPoint as IPEndPoint)?.Address;
        }
        catch (SocketException) { return null; }
    }
}
