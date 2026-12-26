using System.Text;
using FiveHead;
using static System.FormattableString;

internal static class Log
{
    public static byte[] Make(int size)
    {
        var rng = new Rng(1);
        var text = new StringBuilder();
        var time = 0;
        while (text.Length < size)
        {
            time += rng.Below(400);
            text.Append(MakeTime(time)).Append(' ').Append(MakeEvent(rng)).Append('\n');
        }
        return Encoding.ASCII.GetBytes(text.ToString(0, size));
    }

    private static string MakeTime(int ms)
    {
        var seconds = ms / 1000;
        var minutes = seconds / 60;
        var hours = minutes / 60;
        return Invariant($"2026-10-{5 + hours / 24:D2}T{hours % 24:D2}:{minutes % 60:D2}:{seconds % 60:D2}.{ms % 1000:D3}Z");
    }

    /// <summary>Draws in the order of the line.</summary>
    private static string MakeEvent(Rng rng)
    {
        var kind = rng.Below(10);
        var screen = Invariant($"SCR-{1 + rng.Below(3000):D6}");
        return kind switch
        {
            < 6 => Invariant($"INFO player {screen} played cmp-{1 + rng.Below(80):D3} for {7800 + rng.Below(8) * 1000 + rng.Below(400)} ms, loaded in {20 + rng.Below(300)} ms"),
            6 => Invariant($"WARN player {screen} skipped cmp-{1 + rng.Below(80):D3}: creative is not in the cache"),
            7 => Invariant($"ERROR network {screen} lost its connection for {rng.Below(90_000)} ms, retry {1 + rng.Below(5)}"),
            _ => Invariant($"INFO sync {screen} fetched {1 + rng.Below(40)} files, {rng.Next()} bytes, etag {rng.Next():x8}"),
        };
    }
}
