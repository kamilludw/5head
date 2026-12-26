using FiveHead;

var market = new Market(new Rng(91));
var history = Enumerable.Range(0, 28).Select(day => Enumerable.Range(0, 10_000).Select(_ => market.DrawAuction(day)).ToArray()).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var day = 14 + rng.Below(14);
    var learningDays = 7 + rng.Below(8);
    var least = 60 + rng.Below(240);
    var segments = Segment.Group(history[(day - learningDays)..day]);
    var floors = segments.Where(entry => entry.Value.Auctions >= least).ToDictionary(entry => entry.Key, entry => entry.Value.BestFloor());

    var hash = new Hash();
    hash.AddInt(segments.Count);
    hash.AddInt(floors.Count);
    foreach (var (key, (auctions, cents, expected)) in floors.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(key);
        hash.AddInt(auctions);
        hash.AddInt(cents);
        hash.AddFloat(expected);
    }
    var replays = Replay.Run(history[day], floors);
    foreach (var country in Pool.Countries) replays[country].AddTo(hash);
    return hash.Value;
});

/// <param name="Highest">0 if nobody bid.</param>
/// <param name="Second">0 if fewer than two bid.</param>
internal sealed record Auction(string Country, string Venue, int Block, int FloorCents, int Highest, int Second)
{
    public const int Levels = 4;

    /// <summary>Its segments, from fine to coarse.</summary>
    public string[] Keys() => [$"{Country}|{Venue}|{Block}", $"{Country}|{Venue}", Country, "all"];
}

internal sealed record Floor(int Auctions, int Cents, double Expected);

internal sealed class Segment
{
    private readonly List<int> highest = [];
    private readonly List<int> second = [];

    public int Auctions => highest.Count;

    public static Dictionary<string, Segment> Group(Auction[][] days)
    {
        var segments = new Dictionary<string, Segment>();
        foreach (var auctions in days)
        {
            foreach (var auction in auctions)
            {
                if (auction.Highest == 0) continue;
                foreach (var key in auction.Keys())
                {
                    if (!segments.TryGetValue(key, out var segment)) segments[key] = segment = new Segment();
                    segment.highest.Add(auction.Highest);
                    segment.second.Add(auction.Second);
                }
            }
        }
        return segments;
    }

    /// <summary>The floor that would have earned the most.</summary>
    public Floor BestFloor()
    {
        highest.Sort((a, b) => b.CompareTo(a));
        second.Sort((a, b) => b.CompareTo(a));
        var (best, cents) = (0L, 0);
        var (paidSecond, secondSum) = (0, 0L);
        for (var n = 0; n < highest.Count; n++)
        {
            var floor = highest[n];
            while (paidSecond < second.Count && second[paidSecond] >= floor) secondSum += second[paidSecond++];
            // Among equal bids only the last counts every sale; those before it come out lower and do no harm.
            var revenue = secondSum + (long)floor * (n + 1 - paidSecond);
            if (revenue >= best) (best, cents) = (revenue, floor);
        }
        return new Floor(highest.Count, cents, (double)best / highest.Count);
    }
}

internal sealed class Takings
{
    public int Sold { get; private set; }
    public int Cents { get; private set; }

    public void Sell(Auction auction, int floorCents)
    {
        if (auction.Highest < floorCents) return;
        Sold++;
        Cents += Math.Max(auction.Second, floorCents);
    }
}

/// <summary>What one country would have earned in a day.</summary>
internal sealed class Replay
{
    private readonly Takings learnt = new();
    private readonly Takings old = new();
    /// <summary>How many auctions got their floor from the n-th of their segments.</summary>
    private readonly int[] levels = new int[Auction.Levels];
    private int auctions;

    public static Dictionary<string, Replay> Run(Auction[] auctions, Dictionary<string, Floor> floors)
    {
        var replays = Pool.Countries.ToDictionary(country => country, _ => new Replay());
        foreach (var auction in auctions) replays[auction.Country].Add(auction, floors);
        return replays;
    }

    private void Add(Auction auction, Dictionary<string, Floor> floors)
    {
        auctions++;
        learnt.Sell(auction, FindFloor(auction, floors));
        old.Sell(auction, auction.FloorCents);
    }

    private int FindFloor(Auction auction, Dictionary<string, Floor> floors)
    {
        var keys = auction.Keys();
        for (var level = 0; level < keys.Length; level++)
        {
            if (!floors.TryGetValue(keys[level], out var floor)) continue;
            levels[level]++;
            return floor.Cents;
        }
        return auction.FloorCents;
    }

    public void AddTo(Hash hash)
    {
        hash.AddInt(auctions);
        hash.AddInt(learnt.Sold);
        hash.AddInt(learnt.Cents);
        hash.AddInt(old.Sold);
        hash.AddInt(old.Cents);
        foreach (var count in levels) hash.AddInt(count);
        hash.AddFloat(old.Cents == 0 ? 0 : (double)learnt.Cents / old.Cents - 1);
    }
}

internal sealed class Market(Rng rng)
{
    // Fields are initialised in this order, which is the order of the draws.
    private readonly double[] countryWorth = [.. Pool.Countries.Select(_ => 80.0 + rng.Below(240))];
    private readonly double[] venueWorth = [.. Pool.Venues.Select(_ => 0.5 + rng.Float())];
    private readonly double[] blockWorth = [.. Enumerable.Range(0, 6).Select(_ => 0.6 + rng.Float() * 0.8)];

    public Auction DrawAuction(int day)
    {
        var country = DrawSkewed(countryWorth.Length);
        var venue = DrawSkewed(venueWorth.Length);
        var block = rng.Below(blockWorth.Length);
        var floorCents = 30 + rng.Below(100);
        var worth = countryWorth[country] * venueWorth[venue] * blockWorth[block] * (1 + 0.01 * day);
        var (highest, second) = (0, 0);
        for (var bidders = rng.Below(7); bidders > 0; bidders--)
        {
            var z = (rng.Float() + rng.Float() + rng.Float() + rng.Float() - 2) * 0.9;
            var bid = (int)Math.Floor(worth * Maths.Exp(z));
            if (bid > highest) (highest, second) = (bid, highest);
            else if (bid > second) second = bid;
        }
        return new Auction(Pool.Countries[country], Pool.Venues[venue], block, floorCents, highest, second);
    }

    /// <summary>An index below <paramref name="n"/>; low ones are more likely.</summary>
    private int DrawSkewed(int n)
    {
        var u = rng.Float();
        return (int)(u * u * n);
    }
}
