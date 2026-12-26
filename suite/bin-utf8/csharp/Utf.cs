internal static class Utf
{
    public const uint Replacement = 0xfffd;

    /// <summary>Replaces every maximal subpart of a bad sequence with one U+FFFD.</summary>
    public static ReadOnlySpan<uint> DecodeUtf8(ReadOnlySpan<byte> bytes, out int replacements)
    {
        var codePoints = new uint[bytes.Length];
        var count = 0;
        replacements = 0;
        var at = 0;
        while (at < bytes.Length)
        {
            uint lead = bytes[at++];
            if (lead < 0x80)
            {
                codePoints[count++] = lead;
                continue;
            }
            // `low` and `high` are what the next byte may be.
            var (missing, codePoint, low, high) = lead switch
            {
                >= 0xc2 and <= 0xdf => (1, lead & 0x1f, 0x80, 0xbf),
                0xe0 => (2, 0u, 0xa0, 0xbf),
                0xed => (2, 0xdu, 0x80, 0x9f),
                >= 0xe1 and <= 0xef => (2, lead & 0x0f, 0x80, 0xbf),
                0xf0 => (3, 0u, 0x90, 0xbf),
                >= 0xf1 and <= 0xf3 => (3, lead & 0x07, 0x80, 0xbf),
                0xf4 => (3, 4u, 0x80, 0x8f),
                _ => (0, Replacement, 0, 0),
            };
            if (missing == 0) replacements++;
            while (missing > 0 && at < bytes.Length && bytes[at] >= low && bytes[at] <= high)
            {
                codePoint = codePoint << 6 | bytes[at++] & 0x3fu;
                missing--;
                (low, high) = (0x80, 0xbf);
            }
            if (missing > 0)
            {
                codePoint = Replacement;
                replacements++;
            }
            codePoints[count++] = codePoint;
        }
        return codePoints.AsSpan(0, count);
    }

    /// <summary>Returns where the next code point goes.</summary>
    public static int WriteUtf8(byte[] target, int at, uint codePoint)
    {
        switch (codePoint)
        {
            case < 0x80:
                target[at++] = (byte)codePoint;
                break;
            case < 0x800:
                target[at++] = (byte)(0xc0 | codePoint >> 6);
                target[at++] = Continuation(codePoint);
                break;
            case < 0x10000:
                target[at++] = (byte)(0xe0 | codePoint >> 12);
                target[at++] = Continuation(codePoint >> 6);
                target[at++] = Continuation(codePoint);
                break;
            default:
                target[at++] = (byte)(0xf0 | codePoint >> 18);
                target[at++] = Continuation(codePoint >> 12);
                target[at++] = Continuation(codePoint >> 6);
                target[at++] = Continuation(codePoint);
                break;
        }
        return at;
    }

    private static byte Continuation(uint bits) => (byte)(0x80 | bits & 0x3f);

    /// <summary>Little-endian.</summary>
    public static ReadOnlySpan<byte> EncodeUtf16(ReadOnlySpan<uint> codePoints)
    {
        var utf16 = new byte[codePoints.Length * 4];
        var size = 0;
        foreach (var codePoint in codePoints)
        {
            if (codePoint < 0x10000)
            {
                size = WriteUnit(utf16, size, codePoint);
                continue;
            }
            var offset = codePoint - 0x10000;
            size = WriteUnit(utf16, size, 0xd800 | offset >> 10);
            size = WriteUnit(utf16, size, 0xdc00 | offset & 0x3ff);
        }
        return utf16.AsSpan(0, size);
    }

    private static int WriteUnit(byte[] target, int at, uint unit)
    {
        target[at] = (byte)unit;
        target[at + 1] = (byte)(unit >> 8);
        return at + 2;
    }

    /// <summary>For well-formed little-endian UTF-16.</summary>
    public static ReadOnlySpan<byte> Utf16ToUtf8(ReadOnlySpan<byte> utf16)
    {
        var utf8 = new byte[utf16.Length / 2 * 3];
        var size = 0;
        for (var at = 0; at < utf16.Length; at += 2)
        {
            var codePoint = ReadUnit(utf16, at);
            if (codePoint is >= 0xd800 and <= 0xdbff)
            {
                at += 2;
                codePoint = 0x10000 + ((codePoint & 0x3ff) << 10) + (ReadUnit(utf16, at) & 0x3ff);
            }
            size = WriteUtf8(utf8, size, codePoint);
        }
        return utf8.AsSpan(0, size);
    }

    private static uint ReadUnit(ReadOnlySpan<byte> utf16, int at) => (uint)(utf16[at] | utf16[at + 1] << 8);
}
