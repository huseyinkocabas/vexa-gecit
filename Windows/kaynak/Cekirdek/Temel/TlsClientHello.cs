namespace Gecit;

public enum HelloState { NotTls, NeedMore, Complete }

/// <summary>İstemcinin gönderdiği ilk TLS kaydını okur ve iki kayda böler.</summary>
public static class TlsClientHello
{
    public const int RecordHeaderLength = 5;
    public const int MaxRecordBody = 16_384 + 2048;

    /// <summary>Length: kaydın (başlık dahil) toplam uzunluğu; NeedMore durumunda gereken bayt.</summary>
    public static (HelloState State, int Length) Inspect(ReadOnlySpan<byte> data)
    {
        if (data.IsEmpty) return (HelloState.NeedMore, RecordHeaderLength);
        if (data[0] != 0x16) return (HelloState.NotTls, 0);
        if (data.Length >= 2 && data[1] != 0x03) return (HelloState.NotTls, 0);
        if (data.Length < RecordHeaderLength) return (HelloState.NeedMore, RecordHeaderLength);
        var body = data[3] << 8 | data[4];
        if (body is 0 or > MaxRecordBody) return (HelloState.NotTls, 0);
        var total = RecordHeaderLength + body;
        return (data.Length >= total ? HelloState.Complete : HelloState.NeedMore, total);
    }

    /// <summary>Kayıt içindeki (başlık dahil) SNI adının yeri; yoksa null.</summary>
    public static (int Start, int Length)? SniRange(ReadOnlySpan<byte> r)
    {
        var p = RecordHeaderLength;
        if (p + 4 > r.Length || r[p] != 0x01) return null;      // el sıkışma türü: ClientHello
        p += 4;
        if (p + 35 > r.Length) return null;
        p += 34;                                                // sürüm + rastgele
        p += 1 + r[p];                                          // oturum kimliği
        if (p + 2 > r.Length) return null;
        p += 2 + (r[p] << 8 | r[p + 1]);                        // şifre takımları
        if (p + 1 > r.Length) return null;
        p += 1 + r[p];                                          // sıkıştırma
        if (p + 2 > r.Length) return null;
        var end = Math.Min(r.Length, p + 2 + (r[p] << 8 | r[p + 1]));
        p += 2;
        while (p + 4 <= end)
        {
            var type = r[p] << 8 | r[p + 1];
            var len = r[p + 2] << 8 | r[p + 3];
            p += 4;
            if (p + len > end) return null;
            if (type == 0)
            {
                // server_name_list: uint16 uzunluk, sonra (tür u8, uzunluk u16, ad)
                if (len < 5 || r[p + 2] != 0) return null;
                var nameLength = r[p + 3] << 8 | r[p + 4];
                var start = p + 5;
                return nameLength > 0 && start + nameLength <= p + len ? (start, nameLength) : null;
            }
            p += len;
        }
        return null;
    }

    /// <summary>Kaydı, gövdeye göre verilen konumdan iki kayda böler. Konum geçersizse null.</summary>
    public static (byte[] First, byte[] Second)? SplitRecord(ReadOnlySpan<byte> record, int bodyOffset)
    {
        var bodyLength = record.Length - RecordHeaderLength;
        if (bodyLength < 2 || bodyOffset <= 0 || bodyOffset >= bodyLength) return null;
        var body = record[RecordHeaderLength..];
        return (Frame(record, body[..bodyOffset]), Frame(record, body[bodyOffset..]));

        static byte[] Frame(ReadOnlySpan<byte> record, ReadOnlySpan<byte> part)
        {
            var result = new byte[RecordHeaderLength + part.Length];
            record[..3].CopyTo(result);
            result[3] = (byte)(part.Length >> 8);
            result[4] = (byte)part.Length;
            part.CopyTo(result.AsSpan(RecordHeaderLength));
            return result;
        }
    }

    /// <summary>Yönteme göre bölme noktası (kayıt gövdesine göre).</summary>
    public static int? SplitOffset(Strategy strategy, ReadOnlySpan<byte> record)
    {
        if (strategy == Strategy.DnsOnly) return null;
        if (strategy == Strategy.TlsRecordFirst) return 1;
        // Adın iki bayt içi: hiçbir kayıt adın tamamını taşımaz.
        return SniRange(record) is { } sni ? sni.Start - RecordHeaderLength + Math.Min(2, sni.Length - 1) : 1;
    }
}
