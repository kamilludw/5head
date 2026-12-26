using FiveHead;

var pool = Pool.Make(50_000, 1);

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < 10; n++)
    {
        var query = Query.Draw(rng);
        var found = pool.Where(query.Matches).ToList();
        var countries = new Dictionary<string, int>();
        var venues = new Dictionary<string, int>();
        var cities = new Dictionary<string, int>();
        foreach (var screen in found)
        {
            Count(countries, screen.Country);
            Count(venues, screen.Venue);
            Count(cities, screen.City);
        }
        found.Sort((a, b) => a.WeeklyImpressions != b.WeeklyImpressions ? b.WeeklyImpressions.CompareTo(a.WeeklyImpressions) : a.Id.CompareTo(b.Id));

        hash.AddInt(found.Count);
        HashFacet(hash, countries);
        HashFacet(hash, venues);
        HashFacet(hash, cities);
        foreach (var screen in found.Skip(query.Page * 50).Take(50)) hash.AddInt(screen.Id);
    }
    return hash.Value;
});

static void Count(Dictionary<string, int> facet, string key) => facet[key] = facet.GetValueOrDefault(key) + 1;

static void HashFacet(Hash hash, Dictionary<string, int> facet)
{
    foreach (var (key, count) in facet.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(key);
        hash.AddInt(count);
    }
}

internal sealed record Query(string Country, string VenueA, string VenueB, int Category, int MaxFloor, int MinImpressions, string Tag, bool Portrait, int Page)
{
    public static Query Draw(Rng rng) => new(
        Pool.Countries[rng.Below(12)], Pool.Venues[rng.Below(16)], Pool.Venues[rng.Below(16)], rng.Below(24),
        500 + rng.Below(1500), rng.Below(100_000), Pool.Tags[rng.Below(32)], rng.Below(2) == 1, rng.Below(5));

    public bool Matches(Screen s) =>
        s.Country != Country && s.Venue != VenueA && s.Venue != VenueB
        && (s.BlockedCategories >> Category & 1) == 0
        && s.FloorCents <= MaxFloor && s.WeeklyImpressions >= MinImpressions
        && !s.Tags.Contains(Tag)
        && (!Portrait || s.Height > s.Width);
}
