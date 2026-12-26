using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;

internal enum Sky
{
    [JsonStringEnumMemberName("sun")] Sun,
    [JsonStringEnumMemberName("cloud")] Cloud,
    [JsonStringEnumMemberName("rain")] Rain,
    [JsonStringEnumMemberName("snow")] Snow,
    [JsonStringEnumMemberName("fog")] Fog,
}

internal enum Status
{
    [JsonStringEnumMemberName("ok")] Ok,
    [JsonStringEnumMemberName("unavailable")] Unavailable,
}

internal sealed record Weather(int At, Sky Sky, int TempDeci);

/// <summary>Live if it has a score.</summary>
internal sealed record Match(int Id, int At, string Home, string Away, int Kickoff, Score? Score);

internal sealed record Stock(int At, Dictionary<string, int> Available);

internal sealed record Price(int Cents, int? WasCents, int DiscountPct, int ValidUntil);

internal sealed class Feed<T>(Status status)
{
    public Status Status => status;
    public int Kept { get; set; }
    public int Rejected { get; set; }
    public Dictionary<string, T> ByKey { get; } = [];
}

/// <summary>What the providers send, as UTF-8.</summary>
internal sealed record Snapshot(byte[] Weather, byte[] Fixtures, byte[] Stock, byte[] Prices);

internal sealed record RawWeather(List<RawObservation> Observations);
internal sealed record RawObservation(string City, int At, string Code, int? TempDeci);
internal sealed record RawFixtures(List<RawMatch> Matches);
internal sealed record RawMatch(int Id, string Country, string Home, string Away, int Kickoff, string Status, Score? Score, int UpdatedAt);
internal sealed record Score(int Home, int Away);
internal sealed record RawStock(List<RawStore> Stores);
internal sealed record RawStore(string City, int UpdatedAt, List<RawLevel> Levels);
internal sealed record RawLevel(string Sku, int Qty, int? Reserved);
internal sealed record RawPrices(List<RawPrice> Prices);
internal sealed record RawPrice(string Country, string Sku, int Cents, int? ListCents, int ValidUntil);

internal sealed record Feeds(Feed<Weather> Weather, Feed<List<Match>> Fixtures, Feed<Stock> Stock, Feed<Dictionary<string, Price>> Prices)
{
    public static Feeds Load(Snapshot snapshot) => new(
        Load(snapshot.Weather, Json.Providers.RawWeather, Normalise),
        Load(snapshot.Fixtures, Json.Providers.RawFixtures, Normalise),
        Load(snapshot.Stock, Json.Providers.RawStock, Normalise),
        Load(snapshot.Prices, Json.Providers.RawPrices, Normalise));

    private static Feed<T> Load<TRaw, T>(byte[] text, JsonTypeInfo<TRaw> type, Func<TRaw, Feed<T>> normalise)
    {
        try
        {
            return JsonSerializer.Deserialize(text, type) is { } raw ? normalise(raw) : new Feed<T>(Status.Unavailable);
        }
        catch (JsonException)
        {
            return new Feed<T>(Status.Unavailable);
        }
    }

    private static Sky? SkyOf(string code) => code switch
    {
        "clear" or "fair" => Sky.Sun,
        "partly" or "overcast" => Sky.Cloud,
        "drizzle" or "showers" => Sky.Rain,
        "sleet" or "snow" => Sky.Snow,
        "mist" => Sky.Fog,
        _ => null,
    };

    private static Feed<Weather> Normalise(RawWeather raw)
    {
        var feed = new Feed<Weather>(Status.Ok);
        foreach (var (city, at, code, tempDeci) in raw.Observations)
        {
            if (SkyOf(code) is not { } sky || tempDeci is not (>= -600 and <= 600 and var valid))
            {
                feed.Rejected++;
                continue;
            }
            feed.Kept++;
            if (!feed.ByKey.TryGetValue(city, out var known) || known.At < at) feed.ByKey[city] = new Weather(at, sky, valid);
        }
        return feed;
    }

    private static Feed<List<Match>> Normalise(RawFixtures raw)
    {
        var feed = new Feed<List<Match>>(Status.Ok);
        foreach (var (id, country, home, away, kickoff, status, score, updatedAt) in raw.Matches)
        {
            if (status is "final" or "postponed") continue;
            if (!(status == "scheduled" || status == "live" && score is not null))
            {
                feed.Rejected++;
                continue;
            }
            feed.Kept++;
            if (!feed.ByKey.TryGetValue(country, out var matches)) feed.ByKey[country] = matches = [];
            matches.Add(new Match(id, updatedAt, home, away, kickoff, status == "live" ? score : null));
        }
        foreach (var matches in feed.ByKey.Values) matches.Sort((a, b) => (a.Kickoff, a.Id).CompareTo((b.Kickoff, b.Id)));
        return feed;
    }

    private static Feed<Stock> Normalise(RawStock raw)
    {
        var feed = new Feed<Stock>(Status.Ok);
        foreach (var (city, updatedAt, levels) in raw.Stores)
        {
            var available = new Dictionary<string, int>();
            foreach (var (sku, qty, reserved) in levels)
            {
                if (qty < 0)
                {
                    feed.Rejected++;
                    continue;
                }
                feed.Kept++;
                available[sku] = Math.Max(0, qty - (reserved ?? 0));
            }
            if (!feed.ByKey.TryGetValue(city, out var known) || known.At < updatedAt) feed.ByKey[city] = new Stock(updatedAt, available);
        }
        return feed;
    }

    private static Feed<Dictionary<string, Price>> Normalise(RawPrices raw)
    {
        var feed = new Feed<Dictionary<string, Price>>(Status.Ok);
        foreach (var (country, sku, cents, listCents, validUntil) in raw.Prices)
        {
            if (cents <= 0)
            {
                feed.Rejected++;
                continue;
            }
            feed.Kept++;
            if (!feed.ByKey.TryGetValue(country, out var bySku)) feed.ByKey[country] = bySku = [];
            bySku[sku] = listCents is { } list && list > cents
                ? new Price(cents, list, (list - cents) * 100 / list, validUntil)
                : new Price(cents, null, 0, validUntil);
        }
        return feed;
    }
}
