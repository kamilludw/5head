using System.Diagnostics;
using System.Globalization;

namespace FiveHead;

/// <summary>What every suite project shares; see suite/CONTRACT.md.</summary>
public static class Bench
{
    /// <summary>Times the iteration for as many rounds as the first argument says and prints the result as one JSON line.</summary>
    public static void Run(string[] args, Func<int, uint> iteration)
    {
        var rounds = args.Length > 0 ? int.Parse(args[0], CultureInfo.InvariantCulture) : 10;
        var iterationsMs = new double[rounds];
        var checksum = new Hash();
        for (var i = 0; i < rounds; i++)
        {
            var start = Stopwatch.GetTimestamp();
            var result = iteration(i);
            iterationsMs[i] = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
            checksum.Add(result);
        }
        PrintResult(checksum.Value, iterationsMs);
    }

    public static void PrintResult(uint checksum, IEnumerable<double> iterationsMs)
    {
        var times = string.Join(',', iterationsMs.Select(ms => ms.ToString(CultureInfo.InvariantCulture)));
        Console.WriteLine($$"""{"checksum":"{{checksum:x8}}","iterationsMs":[{{times}}]}""");
    }
}

/// <summary>xorshift32</summary>
public sealed class Rng(uint seed)
{
    // Spread small seeds, and avoid the one state xorshift never leaves.
    private uint state = Math.Max((seed + 1) * 0x9e3779b1, 1);

    public uint Next()
    {
        var s = state;
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        return state = s;
    }

    /// <summary>An integer in [0, n).</summary>
    public int Below(int n) => (int)(Next() % (uint)n);

    /// <summary>A double in [0, 1).</summary>
    public double Float() => Next() / 4294967296.0;
}

/// <summary>FNV-1a over 32-bit words.</summary>
public sealed class Hash
{
    public uint Value { get; private set; } = 0x811c9dc5;

    public void Add(uint n) => Value = (Value ^ n) * 0x01000193;

    /// <summary>The low 32 bits.</summary>
    public void AddInt(long n) => Add((uint)n);

    /// <summary>The exact bits.</summary>
    public void AddFloat(double x)
    {
        var bits = BitConverter.DoubleToUInt64Bits(x);
        Add((uint)(bits >> 32));
        Add((uint)bits);
    }

    /// <summary>Every code point, then their number.</summary>
    public void AddString(string s)
    {
        var length = 0;
        foreach (var rune in s.EnumerateRunes())
        {
            Add((uint)rune.Value);
            length++;
        }
        AddInt(length);
    }

    /// <summary>Every byte, then their number.</summary>
    public void AddBytes(ReadOnlySpan<byte> bytes)
    {
        foreach (var b in bytes) Add(b);
        AddInt(bytes.Length);
    }
}
