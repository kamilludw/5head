using System.Text.Json;
using FiveHead;

var pool = Pool.Make(25_000, 1);
var cities = pool.Select(screen => screen.City).Distinct().ToArray();
var snapshots = Enumerable.Range(0, 7).Select(s => Providers.MakeSnapshot(s, cities)).ToArray();

Bench.Run(args, i =>
{
    var now = Providers.TakenAt(i % 7) + new Rng((uint)i).Below(1800);
    var feeds = Feeds.Load(snapshots[i % 7]);
    var document = new Document(
        now,
        [
            FeedState.Of("weather", feeds.Weather),
            FeedState.Of("fixtures", feeds.Fixtures),
            FeedState.Of("stock", feeds.Stock),
            FeedState.Of("prices", feeds.Prices),
        ],
        Array.ConvertAll(pool, screen => Decision.Of(screen, Campaign.All[(screen.Id + i) % 4], feeds, now)));

    var hash = new Hash();
    var text = JsonSerializer.SerializeToUtf8Bytes(document, Json.Decisions.Document);
    if (i % 8 == 7) hash.AddBytes(text);
    else hash.AddInt(text.Length);
    return hash.Value;
});

internal sealed record Document(int Now, FeedState[] Feeds, Decision[] Decisions);

internal sealed record FeedState(string Name, Status Status, int Kept, int Rejected)
{
    public static FeedState Of<T>(string name, Feed<T> feed) => new(name, feed.Status, feed.Kept, feed.Rejected);
}

internal static class Providers
{
    private static readonly string[] Codes = ["clear", "fair", "partly", "overcast", "drizzle", "showers", "sleet", "snow", "mist", "haze"];
    private static readonly string[] Teams = ["Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"];
    private static readonly string[] Statuses = ["live", "live", "scheduled", "scheduled", "scheduled", "final", "postponed", "suspended"];
    private static readonly string[] Skus = ["umbrella", "lemonade", "scarf", "flat-white", "poncho", "sun-cream", "gloves", "iced-tea", "boots", "cap", "muffin", "thermos"];

    public static int TakenAt(int s) => 1_798_020_000 + s * 10_800;

    public static Snapshot MakeSnapshot(int s, string[] cities)
    {
        var rng = new Rng((uint)(100 + s));
        var now = TakenAt(s);
        // Arguments are evaluated from left to right, which is the order of the draws.
        var weather = new RawWeather([.. cities.Concat(cities).Select(city => new RawObservation(city, now - rng.Below(3600), Pick(rng, Codes), DrawTemperature(rng)))]);
        var fixtures = new RawFixtures([.. Enumerable.Range(0, 200).Select(id => new RawMatch(
            id, Pick(rng, Pool.Countries), Pick(rng, Teams), Pick(rng, Teams), now - 7200 + rng.Below(43_200), Pick(rng, Statuses),
            rng.Below(4) != 0 ? new Score(rng.Below(5), rng.Below(5)) : null, now - rng.Below(900)))]);
        var stock = new RawStock([.. cities.Concat(cities.Where((_, n) => n % 10 == 0)).Select(city => new RawStore(
            city, now - rng.Below(4500), [.. Skus.Select(sku => new RawLevel(sku, rng.Below(40) - 2, rng.Below(3) == 0 ? rng.Below(8) : null))]))]);
        var prices = new RawPrices([.. Pool.Countries.SelectMany(_ => Skus, (country, sku) => new RawPrice(
            country, sku, rng.Below(3000) - 50, rng.Below(2) == 0 ? 1500 + rng.Below(2500) : null, now - 600 + rng.Below(20_000)))]);

        byte[][] texts =
        [
            JsonSerializer.SerializeToUtf8Bytes(weather, Json.Providers.RawWeather),
            JsonSerializer.SerializeToUtf8Bytes(fixtures, Json.Providers.RawFixtures),
            JsonSerializer.SerializeToUtf8Bytes(stock, Json.Providers.RawStock),
            JsonSerializer.SerializeToUtf8Bytes(prices, Json.Providers.RawPrices),
        ];
        if (s < texts.Length) texts[s] = texts[s][..^2];
        return new Snapshot(texts[0], texts[1], texts[2], texts[3]);
    }

    private static string Pick(Rng rng, string[] from) => from[rng.Below(from.Length)];

    private static int? DrawTemperature(Rng rng) => rng.Below(20) switch
    {
        0 => null,
        1 => 9999,
        _ => rng.Below(480) - 120,
    };
}
