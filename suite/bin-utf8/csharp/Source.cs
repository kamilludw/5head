using FiveHead;

/// <summary>Runs of code points as UTF-8, with a damaged sequence here and there.</summary>
internal static class Source
{
    /// <summary>More bytes than a run and the damage behind it can have.</summary>
    private const int LongestRun = 64;

    /// <summary>At least <paramref name="size"/> bytes.</summary>
    public static byte[] Make(Rng rng, int size)
    {
        var bytes = new byte[size + LongestRun];
        var at = 0;
        while (at < size)
        {
            foreach (var codePoint in DrawRun(rng)) at = Utf.WriteUtf8(bytes, at, codePoint);
            if (rng.Below(8) != 0) continue;
            foreach (var value in DrawDamage(rng)) bytes[at++] = value;
        }
        return bytes;
    }

    private static uint[] DrawRun(Rng rng)
    {
        var (shortest, lengths, first, count) = rng.Below(20) switch
        {
            < 12 => (4, 12, 0x20, 95),
            < 16 => (1, 4, 0x80, 0x780),
            < 19 => (1, 6, 0x800, 0xf000),
            _ => (1, 3, 0x10000, 0x100000),
        };
        var run = new uint[shortest + rng.Below(lengths)];
        for (var n = 0; n < run.Length; n++)
        {
            var codePoint = first + rng.Below(count);
            // Skip the surrogates.
            if (codePoint is >= 0xd800 and < 0x10000) codePoint += 0x800;
            run[n] = (uint)codePoint;
        }
        return run;
    }

    private static byte[] DrawDamage(Rng rng)
    {
        return rng.Below(8) switch
        {
            0 => [Continuation()],
            1 => [0xe1, Continuation()],
            2 => [0xf1, Continuation(), Continuation()],
            3 => [0xc0, Continuation()],
            4 => [0xe0, Between(0x80, 32), Continuation()],
            5 => [0xed, Between(0xa0, 32), Continuation()],
            6 => [0xf4, Between(0x90, 48), Continuation(), Continuation()],
            _ => [Between(0xf5, 11)],
        };

        byte Between(int first, int count) => (byte)(first + rng.Below(count));
        byte Continuation() => Between(0x80, 64);
    }
}
