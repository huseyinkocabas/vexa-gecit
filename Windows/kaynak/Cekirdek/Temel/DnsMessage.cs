using System.Net;
using System.Text;

namespace Gecit;

public enum DnsRecordType : ushort { A = 1, Aaaa = 28 }

public sealed record DnsAnswer(string Address, uint Ttl);

public sealed class DnsParseException(string message, int? responseCode = null) : Exception(message)
{
    public int? ResponseCode { get; } = responseCode;
}

/// <summary>DoH üzerinden A/AAAA sorgusu için gereken kadar DNS ileti biçimi (RFC 1035, RFC 8484).</summary>
public static class DnsMessage
{
    public static byte[] Query(string name, DnsRecordType type)
    {
        var output = new List<byte> { 0, 0, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0 };
        foreach (var label in name.Split('.', StringSplitOptions.RemoveEmptyEntries))
        {
            var bytes = Encoding.UTF8.GetBytes(label);
            var length = Math.Min(bytes.Length, 63);
            output.Add((byte)length);
            output.AddRange(bytes.AsSpan(0, length));
        }
        output.AddRange([0, (byte)((ushort)type >> 8), (byte)type, 0, 1]);
        return [.. output];
    }

    public static List<DnsAnswer> Parse(ReadOnlySpan<byte> m, DnsRecordType type)
    {
        if (m.Length < 12) throw Truncated();
        var rcode = m[3] & 0x0F;
        if (rcode != 0) throw new DnsParseException($"DNS yanıt kodu {rcode}", rcode);
        var questions = m[4] << 8 | m[5];
        var answers = m[6] << 8 | m[7];
        var p = 12;
        for (var i = 0; i < questions; i++) p = SkipName(m, p) + 4;
        var result = new List<DnsAnswer>();
        for (var i = 0; i < answers; i++)
        {
            p = SkipName(m, p);
            if (p + 10 > m.Length) throw Truncated();
            var rtype = m[p] << 8 | m[p + 1];
            var ttl = (uint)m[p + 4] << 24 | (uint)m[p + 5] << 16 | (uint)m[p + 6] << 8 | m[p + 7];
            var length = m[p + 8] << 8 | m[p + 9];
            p += 10;
            if (p + length > m.Length) throw Truncated();
            if (rtype == (int)type && length == (type == DnsRecordType.A ? 4 : 16))
                result.Add(new DnsAnswer(new IPAddress(m.Slice(p, length)).ToString(), ttl));
            p += length;
        }
        return result;
    }

    private static int SkipName(ReadOnlySpan<byte> m, int p)
    {
        for (var hops = 0; hops <= 128; hops++)
        {
            if (p >= m.Length) throw Truncated();
            int length = m[p];
            if (length == 0) return p + 1;
            if ((length & 0xC0) == 0xC0) return p + 1 < m.Length ? p + 2 : throw Truncated();
            if ((length & 0xC0) != 0) break;
            p += 1 + length;
        }
        throw new DnsParseException("bozuk DNS adı");
    }

    private static DnsParseException Truncated() => new("eksik DNS yanıtı");
}
