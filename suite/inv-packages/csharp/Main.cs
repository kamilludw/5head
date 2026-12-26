using FiveHead;

const int Briefs = 24;

var offers = Offer.MakeAll(Pool.Make(5_000, 3));
var peopleRng = new Rng(3);
var people = new int[Offer.SegmentCount];
for (var segment = 0; segment < people.Length; segment++) people[segment] = 200 + peopleRng.Below(5000);

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < Briefs; n++)
    {
        var package = Package.Build(Brief.Draw(rng, people), offers);
        foreach (var id in package.ScreenIds) hash.AddInt(id);
        hash.AddInt(package.CostCents);
        hash.AddInt(package.Value);
        hash.AddInt(package.SegmentsCovered);
        hash.AddInt(package.Evaluations);
    }
    return hash.Value;
});

/// <summary>What a package can be built from: a screen, its weekly price and the segments it reaches.</summary>
internal sealed record Offer(Screen Screen, long CostCents, int[] Segments)
{
    public const int SegmentCount = Pool.CityCount * SegmentsPerCity;
    private const int SegmentsPerCity = 20;

    public static Offer[] MakeAll(Screen[] pool)
    {
        var cities = new Dictionary<string, int>();
        foreach (var screen in pool) cities.TryAdd(screen.City, cities.Count);
        return pool.Select(screen => Make(screen, cities[screen.City])).ToArray();
    }

    private static Offer Make(Screen screen, int city)
    {
        var rng = new Rng((uint)screen.Id);
        var segments = new SortedSet<int>();
        for (var n = 0; n < 12; n++) segments.Add(city * SegmentsPerCity + rng.Below(SegmentsPerCity));
        var visits = 24 + rng.Below(24);
        for (var n = 0; n < visits; n++)
        {
            var u = rng.Float();
            segments.Add((int)(u * u * SegmentCount));
        }
        return new Offer(screen, 1 + (long)screen.FloorCents * screen.WeeklyImpressions / 1000, segments.ToArray());
    }

    public long ValueOf(long[] segmentValues)
    {
        var value = 0L;
        foreach (var segment in Segments) value += segmentValues[segment];
        return value;
    }
}

/// <param name="SegmentValues">What reaching each segment is worth to this advertiser.</param>
internal sealed record Brief(long BudgetCents, int MaxPerCity, int Category, string ExcludedVenue, long[] SegmentValues)
{
    public static Brief Draw(Rng rng, int[] people) => new(
        (5 + rng.Below(60)) * 5_000, 2 + rng.Below(8), rng.Below(24), Pool.Venues[rng.Below(16)],
        people.Select(n => (long)n * rng.Below(4)).ToArray());

    public bool Allows(Screen screen) => (screen.BlockedCategories >> Category & 1) == 0 && screen.Venue != ExcludedVenue;
}

/// <summary><paramref name="Value"/> was right when <paramref name="Round"/> screens had been chosen, and can only have fallen since.</summary>
internal readonly record struct Candidate(Offer Offer, long Value, int Round)
{
    public bool IsBetterThan(Candidate other)
    {
        var left = Value * other.Offer.CostCents;
        var right = other.Value * Offer.CostCents;
        return left != right ? left > right : Offer.Screen.Id < other.Offer.Screen.Id;
    }
}

/// <summary>A binary heap with the best candidate on top.</summary>
internal sealed class CandidateHeap
{
    private readonly List<Candidate> items;

    public CandidateHeap(IEnumerable<Candidate> candidates)
    {
        items = candidates.ToList();
        for (var i = items.Count / 2 - 1; i >= 0; i--) SiftDown(i);
    }

    public void Push(Candidate item)
    {
        var i = items.Count;
        items.Add(item);
        while (i > 0)
        {
            var parent = (i - 1) / 2;
            if (!item.IsBetterThan(items[parent])) break;
            items[i] = items[parent];
            i = parent;
        }
        items[i] = item;
    }

    public bool TryPop(out Candidate top)
    {
        top = default;
        if (items.Count == 0) return false;
        top = items[0];
        items[0] = items[^1];
        items.RemoveAt(items.Count - 1);
        if (items.Count > 0) SiftDown(0);
        return true;
    }

    private void SiftDown(int i)
    {
        var item = items[i];
        while (true)
        {
            var child = 2 * i + 1;
            if (child >= items.Count) break;
            if (child + 1 < items.Count && items[child + 1].IsBetterThan(items[child])) child++;
            if (!items[child].IsBetterThan(item)) break;
            items[i] = items[child];
            i = child;
        }
        items[i] = item;
    }
}

internal sealed record Package(List<int> ScreenIds, long CostCents, long Value, int SegmentsCovered, int Evaluations)
{
    /// <summary>Lazy greedy: the best value for money first, computed again only on top of the heap.</summary>
    public static Package Build(Brief brief, Offer[] offers)
    {
        var uncovered = brief.SegmentValues.ToArray();
        var heap = new CandidateHeap(offers.Where(offer => brief.Allows(offer.Screen)).Select(offer => new Candidate(offer, offer.ValueOf(uncovered), 0)));
        var chosenPerCity = new Dictionary<string, int>();
        var screenIds = new List<int>();
        var costCents = 0L;
        var value = 0L;
        var segmentsCovered = 0;
        var evaluations = 0;

        while (heap.TryPop(out var best))
        {
            var offer = best.Offer;
            var inCity = chosenPerCity.GetValueOrDefault(offer.Screen.City);
            if (costCents + offer.CostCents > brief.BudgetCents || inCity >= brief.MaxPerCity) continue;
            if (best.Round < screenIds.Count)
            {
                var fresh = offer.ValueOf(uncovered);
                evaluations++;
                if (fresh > 0) heap.Push(new Candidate(offer, fresh, screenIds.Count));
                continue;
            }
            screenIds.Add(offer.Screen.Id);
            costCents += offer.CostCents;
            value += best.Value;
            chosenPerCity[offer.Screen.City] = inCity + 1;
            foreach (var segment in offer.Segments)
            {
                if (uncovered[segment] > 0) segmentsCovered++;
                uncovered[segment] = 0;
            }
        }
        return new Package(screenIds, costCents, value, segmentsCovered, evaluations);
    }
}
