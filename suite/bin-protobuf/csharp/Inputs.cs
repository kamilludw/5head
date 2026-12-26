using FiveHead;
using static System.FormattableString;

internal static class Inputs
{
    private static readonly string[] Places = ["", "Main hall", "Café am Bahnhof", "Østre gate", "駅前 2番", "Rooftop 🌇 west"];

    public static (Request Request, Trace Trace)[] Make(int count)
    {
        var rng = new Rng(1);
        return [.. Pool.Make(count, 1).Select(screen => (MakeRequest(rng, screen), MakeTrace(rng)))];
    }

    // Initialisers run in the order in which they are written, which is the order of the draws.
    private static Request MakeRequest(Rng rng, FiveHead.Screen screen) => new()
    {
        Id = Invariant($"{rng.Next():x8}-{rng.Next():x8}"),
        Test = rng.Below(10) == 0,
        Screen = new Screen
        {
            Code = screen.Code,
            Place = Places[rng.Below(Places.Length)],
            LatMicro = (long)Math.Floor(screen.Lat * 1_000_000),
            LonMicro = (long)Math.Floor(screen.Lon * 1_000_000),
            Width = (ulong)screen.Width,
            Height = (ulong)screen.Height,
            Token = Repeat(16, _ => (byte)rng.Below(256)).ToArray(),
        },
        Spots = Repeat(1 + rng.Below(3), n => MakeSpot(rng, (ulong)n + 1)),
        BlockedCategories = Repeat(rng.Below(20), _ => (ulong)rng.Below(1000)),
        BlockedDomains = Repeat(rng.Below(6), _ => Invariant($"brand{rng.Below(500)}.example")),
    };

    private static Spot MakeSpot(Rng rng, ulong id) => new()
    {
        Id = id,
        Floor = rng.Below(2000) / 100.0,
        Impressions = 1 + rng.Float() * 40,
        DurationsMs = Repeat(1 + rng.Below(4), _ => 1000 * (5 + (ulong)rng.Below(26))),
        Deals = Repeat(rng.Below(4), _ => MakeDeal(rng)),
    };

    private static Deal MakeDeal(Rng rng) => new()
    {
        Id = Invariant($"deal-{rng.Below(100_000)}"),
        Price = rng.Below(5000) / 100.0,
        BalanceMicros = (long)Math.Floor((rng.Float() - 0.5) * (1L << 50)),
    };

    private static Trace MakeTrace(Rng rng) =>
        new((ulong)Math.Floor(rng.Float() * (1L << 52)), (uint)rng.Below(64), Invariant($"edge-{rng.Below(40)}"));

    private static List<T> Repeat<T>(int count, Func<int, T> make) => Enumerable.Range(0, count).Select(make).ToList();
}
