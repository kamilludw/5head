using System.Globalization;
using System.Numerics;
using System.Text;
using FiveHead;

internal static class Sources
{
    public const int Size = 524_288;

    public static byte[][] Make()
    {
        var rng = new Rng(1);
        return [MakeText(rng), MakeResiduals(rng), MakeHex(rng), MakeMask(rng)];
    }

    private static byte[] MakeText(Rng rng)
    {
        var text = new StringBuilder();
        while (text.Length < Size)
        {
            text.Append(CultureInfo.InvariantCulture, $"{rng.Below(24):D2}:{rng.Below(60):D2} SCR-{rng.Below(3000):D6} played cmp-{rng.Below(80):D3} for {7800 + rng.Below(9000)} ms\n");
        }
        return Encoding.ASCII.GetBytes(text.ToString(0, Size));
    }

    /// <summary>Each group of 16 values is half as common as the one before.</summary>
    private static byte[] MakeResiduals(Rng rng)
    {
        var residuals = new byte[Size];
        for (var n = 0; n < Size; n++)
        {
            var group = Math.Min(BitOperations.LeadingZeroCount(rng.Next()), 15);
            residuals[n] = (byte)(16 * group + rng.Below(16));
        }
        return residuals;
    }

    private static byte[] MakeHex(Rng rng)
    {
        var digits = new byte[Size];
        for (var n = 0; n < Size; n++) digits[n] = "0123456789abcdef"u8[rng.Below(16)];
        return digits;
    }

    private static byte[] MakeMask(Rng rng)
    {
        var mask = new byte[Size];
        for (var from = 0; from < Size;)
        {
            var length = Math.Min(1 + rng.Below(50_000), Size - from);
            mask.AsSpan(from, length).Fill((byte)(255 * rng.Below(2)));
            from += length;
        }
        return mask;
    }
}
