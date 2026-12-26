using System.Globalization;
using FiveHead;

internal abstract record Condition
{
    public abstract bool Holds(Live live);
}

internal sealed record SkyIs(params Sky[] Any) : Condition
{
    public override bool Holds(Live live) => live.Weather is { } weather && Any.Contains(weather.Sky);
}

internal sealed record Temperature(int From, int To) : Condition
{
    public override bool Holds(Live live) => live.Weather is { } weather && weather.TempDeci >= From && weather.TempDeci < To;
}

internal sealed record MatchLive : Condition
{
    public override bool Holds(Live live) => live.Match is { Score: not null };
}

internal sealed record MatchSoon : Condition
{
    private const int Soon = 4 * 3600;

    public override bool Holds(Live live) => live.Match is { Score: null } match && match.Kickoff - live.Now <= Soon;
}

internal sealed record InStock(int AtLeast) : Condition
{
    public override bool Holds(Live live) => live.Available >= AtLeast;
}

internal sealed record Discount(int AtLeastPct) : Condition
{
    public override bool Holds(Live live) => live.Price?.DiscountPct >= AtLeastPct;
}

internal sealed record Hours(int From, int To) : Condition
{
    public override bool Holds(Live live) => live.Hour >= From && live.Hour < To;
}

internal sealed record VenueIs(params string[] Any) : Condition
{
    public override bool Holds(Live live) => Any.Contains(live.Venue);
}

internal sealed record Variant(string Id, params Condition[] When);

/// <summary>In seconds.</summary>
internal sealed record MaxAge(int Weather, int Fixtures, int Stock);

/// <param name="Variants">In order of preference; the last one has no conditions.</param>
internal sealed record Campaign(string Id, string Sku, MaxAge MaxAge, Variant[] Variants)
{
    public static readonly Campaign[] All =
    [
        new("rainwear", "umbrella", new MaxAge(Weather: 3600, Fixtures: 900, Stock: 7200),
        [
            new("rain-deal", new SkyIs(Sky.Rain, Sky.Snow), new InStock(5), new Discount(20)),
            new("rain-nearby", new SkyIs(Sky.Rain, Sky.Snow), new InStock(1)),
            new("grey-commute", new SkyIs(Sky.Cloud, Sky.Fog), new VenueIs("bus_shelter", "metro", "rail", "street")),
            new("dry-deal", new Discount(30)),
            new("cold-snap", new Temperature(-600, 50)),
            new("brand"),
        ]),
        new("cold-drinks", "lemonade", new MaxAge(Weather: 5400, Fixtures: 600, Stock: 3600),
        [
            new("heatwave", new Temperature(280, 600), new InStock(10)),
            new("sunny-match", new SkyIs(Sky.Sun), new MatchLive()),
            new("warm-deal", new Temperature(200, 600), new Discount(15)),
            new("evening", new Hours(17, 23), new VenueIs("cinema", "mall", "pub", "stadium")),
            new("in-stock", new InStock(20)),
            new("brand"),
        ]),
        new("match-day", "scarf", new MaxAge(Weather: 7200, Fixtures: 1800, Stock: 7200),
        [
            new("live-score", new MatchLive(), new VenueIs("gym", "metro", "pub", "stadium", "street")),
            new("kick-off-soon", new MatchSoon(), new InStock(1)),
            new("cold-stand", new Temperature(-600, 80), new InStock(1)),
            new("after-work", new Hours(16, 20), new Discount(10)),
            new("brand"),
        ]),
        new("coffee", "flat-white", new MaxAge(Weather: 1800, Fixtures: 1200, Stock: 5400),
        [
            new("frosty", new Temperature(-600, 30), new Hours(5, 20)),
            new("rainy-break", new SkyIs(Sky.Rain, Sky.Fog), new VenueIs("office", "retail", "university")),
            new("half-time", new MatchLive(), new VenueIs("pub", "stadium")),
            new("offer", new Discount(25), new InStock(1)),
            new("morning", new Hours(5, 11)),
            new("brand"),
        ]),
    ];
}

/// <summary>What a rule may look at, with stale data already gone.</summary>
internal sealed record Live(int Now, int Hour, string Venue, Weather? Weather, Match? Match, int? Available, Price? Price);

/// <summary>Rejects expired data, and keeps what expired and when the rest will.</summary>
internal sealed class Freshness(int now)
{
    public int Until { get; private set; } = (now / 3600 + 1) * 3600;
    public List<string> Stale { get; } = [];

    public bool Accept(string feed, int expires)
    {
        if (expires <= now)
        {
            Stale.Add(feed);
            return false;
        }
        Until = Math.Min(Until, expires);
        return true;
    }
}

internal sealed record Decision(string Screen, string Campaign, string Variant, int Rank, Show Show, List<string> Stale, int Until)
{
    public static Decision Of(Screen screen, Campaign campaign, Feeds feeds, int now)
    {
        var fresh = new Freshness(now);
        var live = LookUp(screen, campaign, feeds, now, fresh);
        var rank = Array.FindIndex(campaign.Variants, variant => Array.TrueForAll(variant.When, condition => condition.Holds(live)));
        var show = new Show(
            screen.City, live.Weather?.Sky, live.Weather?.TempDeci, live.Match is { } match ? Describe(match) : null,
            live.Available, live.Price?.Cents, live.Price?.WasCents);
        return new Decision(screen.Code, campaign.Id, campaign.Variants[rank].Id, rank, show, fresh.Stale, fresh.Until);
    }

    private static Live LookUp(Screen screen, Campaign campaign, Feeds feeds, int now, Freshness fresh)
    {
        var maxAge = campaign.MaxAge;
        var weather = feeds.Weather.ByKey.GetValueOrDefault(screen.City) is { } w && fresh.Accept("weather", w.At + maxAge.Weather) ? w : null;
        var match = CurrentMatch(feeds.Fixtures.ByKey.GetValueOrDefault(screen.Country), now) is { } m && fresh.Accept("fixtures", m.At + maxAge.Fixtures) ? m : null;
        var stock = feeds.Stock.ByKey.GetValueOrDefault(screen.City) is { } s && fresh.Accept("stock", s.At + maxAge.Stock) ? s : null;
        var price = feeds.Prices.ByKey.GetValueOrDefault(screen.Country)?.GetValueOrDefault(campaign.Sku) is { } p && fresh.Accept("prices", p.ValidUntil) ? p : null;
        int? available = stock is not null && stock.Available.TryGetValue(campaign.Sku, out var count) ? count : null;
        return new Live(now, (now / 3600 + UtcOffset(screen.Country)) % 24, screen.Venue, weather, match, available, price);
    }

    private static Match? CurrentMatch(List<Match>? matches, int now) => matches?.Find(m => m.Score is not null) ?? matches?.Find(m => m.Kickoff > now);

    private static int UtcOffset(string country) => country switch
    {
        "GB" or "IE" => 0,
        "EE" or "FI" => 2,
        _ => 1,
    };

    private static string Describe(Match match) => match.Score is var (home, away)
        ? string.Create(CultureInfo.InvariantCulture, $"{match.Home} {home}–{away} {match.Away}")
        : $"{match.Home} v {match.Away}";
}

/// <summary>Absent data is null and left out.</summary>
internal sealed record Show(string City, Sky? Sky, int? TempDeci, string? Match, int? Available, int? Cents, int? WasCents);
