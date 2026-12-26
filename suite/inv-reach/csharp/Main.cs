using System.Numerics;
using FiveHead;

const int Plans = 24;

var panels = Pool.Make(400, 2).Select(Panel.Of).ToArray();

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < Plans; n++)
    {
        var plan = Plan.Draw(rng, panels);
        foreach (var reach in plan.ReachCurve()) hash.AddInt(reach);
        foreach (var people in plan.Frequencies()) hash.AddInt(people);
        hash.AddFloat(plan.EstimateReach());
    }
    return hash.Value;
});

/// <summary>Who saw one screen: exactly, and as a sketch.</summary>
internal sealed record Panel(uint[] Viewers, byte[] Sketch)
{
    public const int Audience = 200_000;
    public const int Words = Audience / 32;
    public const int Registers = 1 << RegisterBits;
    public const int MaxRank = 32 - RegisterBits + 1;
    private const int RegisterBits = 12;

    public static Panel Of(Screen screen)
    {
        var rng = new Rng((uint)screen.Id);
        var viewers = new uint[Words];
        var sketch = new byte[Registers];
        for (var contact = 0; contact < screen.WeeklyImpressions / 4; contact++)
        {
            var u = rng.Float();
            var person = (uint)(u * u * Audience);
            viewers[person / 32] |= 1u << (int)(person % 32);
            var hash = Mix(person + 1);
            var register = hash >> (32 - RegisterBits);
            // The guard bit ends the run of zeros where the hash does.
            var rank = BitOperations.LeadingZeroCount(hash << RegisterBits | 1u << (RegisterBits - 1)) + 1;
            sketch[register] = Math.Max(sketch[register], (byte)rank);
        }
        return new Panel(viewers, sketch);
    }

    /// <summary>The murmur3 finaliser.</summary>
    private static uint Mix(uint h)
    {
        h = (h ^ h >> 16) * 0x85ebca6b;
        h = (h ^ h >> 13) * 0xc2b2ae35;
        return h ^ h >> 16;
    }
}

internal sealed record Plan(Panel[] Panels)
{
    private const int TopFrequency = 10;
    /// <summary>HyperLogLog's bias correction, 0.7213 / (1 + 1.079 / Registers).</summary>
    private const double Alpha = 0.7211100396160289;

    private static readonly double[] InversePowers = Enumerable.Range(0, Panel.MaxRank + 1).Select(rank => 1.0 / (1 << rank)).ToArray();

    public static Plan Draw(Rng rng, Panel[] panels)
    {
        var size = 6 + rng.Below(15);
        var chosen = new List<int>(size);
        while (chosen.Count < size)
        {
            var screen = rng.Below(panels.Length);
            if (!chosen.Contains(screen)) chosen.Add(screen);
        }
        return new Plan(chosen.Select(screen => panels[screen]).ToArray());
    }

    /// <summary>The exact reach after each screen of the plan.</summary>
    public int[] ReachCurve()
    {
        var union = new uint[Panel.Words];
        var curve = new int[Panels.Length];
        for (var i = 0; i < curve.Length; i++)
        {
            var viewers = Panels[i].Viewers;
            var reach = 0;
            for (var w = 0; w < union.Length; w++)
            {
                union[w] |= viewers[w];
                reach += BitOperations.PopCount(union[w]);
            }
            curve[i] = reach;
        }
        return curve;
    }

    /// <summary>How many people saw the plan once, twice, and so on; the last entry is <see cref="TopFrequency"/> or more.</summary>
    public int[] Frequencies()
    {
        var contacts = new byte[Panel.Audience];
        foreach (var panel in Panels)
        {
            for (var w = 0; w < panel.Viewers.Length; w++)
            {
                for (var word = panel.Viewers[w]; word != 0; word &= word - 1) contacts[w * 32 + BitOperations.TrailingZeroCount(word)]++;
            }
        }
        var people = new int[TopFrequency + 1];
        foreach (int n in contacts) people[Math.Min(n, TopFrequency)]++;
        return people[1..];
    }

    public double EstimateReach()
    {
        var union = new byte[Panel.Registers];
        foreach (var panel in Panels)
        {
            for (var r = 0; r < union.Length; r++) union[r] = Math.Max(union[r], panel.Sketch[r]);
        }
        var sum = 0.0;
        var zeros = 0;
        foreach (var rank in union)
        {
            sum += InversePowers[rank];
            if (rank == 0) zeros++;
        }
        const double m = Panel.Registers;
        var estimate = Alpha * m * m / sum;
        return estimate <= 2.5 * m && zeros > 0 ? m * Maths.Ln(m / zeros) : estimate;
    }
}
