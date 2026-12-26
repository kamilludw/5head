using FiveHead;

var sites = Pool.Make(2_000, 5).Select(screen => new Site(screen, Pool.HourlyImpressions(screen))).ToArray();
var campaignRng = new Rng(5);
var campaigns = Enumerable.Range(1, 500).Select(id => Campaign.Draw(campaignRng, id)).ToArray();

Bench.Run(args, i =>
{
    var hash = new Hash();
    Day.Simulate(sites, campaigns, i).AddTo(hash);
    return hash.Value;
});

/// <param name="Hourly">What to expect in each hour of the week.</param>
internal sealed record Site(Screen Screen, int[] Hourly);

internal readonly record struct Request(int Second, int Hour, Screen Screen, int Audience);

internal abstract record Rule
{
    public abstract bool Matches(in Request request);

    public static Rule Draw(Rng rng)
    {
        var rules = new List<Rule>();
        if (rng.Below(2) == 0)
        {
            var from = rng.Below(24);
            rules.Add(new Hours(from, (from + 6 + rng.Below(12)) % 24));
        }
        if (rng.Below(3) == 0) rules.Add(new AnyOf([.. Enumerable.Range(0, 4 + rng.Below(8)).Select(_ => DrawTag(rng))]));
        if (rng.Below(3) == 0) rules.Add(new Not(DrawTag(rng)));
        if (rng.Below(4) == 0) rules.Add(new Portrait());
        if (rng.Below(3) == 0) rules.Add(new MinAudience(rng.Below(12)));
        return new AllOf([.. rules]);
    }

    private static HasTag DrawTag(Rng rng) => new(Pool.Tags[rng.Below(32)]);
}

internal sealed record AllOf(Rule[] Rules) : Rule
{
    public override bool Matches(in Request request)
    {
        foreach (var rule in Rules)
        {
            if (!rule.Matches(request)) return false;
        }
        return true;
    }
}

internal sealed record AnyOf(Rule[] Rules) : Rule
{
    public override bool Matches(in Request request)
    {
        foreach (var rule in Rules)
        {
            if (rule.Matches(request)) return true;
        }
        return false;
    }
}

internal sealed record Not(Rule Rule) : Rule
{
    public override bool Matches(in Request request) => !Rule.Matches(request);
}

internal sealed record HasTag(string Tag) : Rule
{
    public override bool Matches(in Request request) => request.Screen.Tags.Contains(Tag);
}

/// <param name="To">Exclusive; the span may run past midnight.</param>
internal sealed record Hours(int From, int To) : Rule
{
    public override bool Matches(in Request request) =>
        From < To ? request.Hour >= From && request.Hour < To : request.Hour >= From || request.Hour < To;
}

internal sealed record Portrait : Rule
{
    public override bool Matches(in Request request) => request.Screen.Height > request.Screen.Width;
}

internal sealed record MinAudience(int Audience) : Rule
{
    public override bool Matches(in Request request) => request.Audience >= Audience;
}

/// <param name="PeakBoost">Percent added to the bid in peak hours.</param>
/// <param name="CapPerScreen">Plays a day.</param>
/// <param name="Weekdays">Bit d is set if the campaign runs on weekday d.</param>
internal sealed record Campaign(
    int Id, int Advertiser, int BidCents, int PeakBoost, long Budget, int CapPerScreen, int Weekdays,
    string[] Countries, string[] Venues, Rule Rule)
{
    public int Category { get; } = Advertiser % 24;

    // Arguments are evaluated from left to right, which is the order of the draws.
    public static Campaign Draw(Rng rng, int id) => new(
        id, 1 + rng.Below(120), 200 + rng.Below(2300), rng.Below(50), (20 + rng.Below(200)) * 50_000L, 1 + rng.Below(6), 1 + rng.Below(127),
        [.. Pool.Countries.Where(_ => rng.Below(4) == 0)], [.. Pool.Venues.Where(_ => rng.Below(3) == 0)], Rule.Draw(rng));

    public bool RunsOn(int weekday) => (Weekdays >> weekday & 1) == 1;

    public int BidAt(int hour) => hour is 7 or 8 or 16 or 17 or 18 ? BidCents * (100 + PeakBoost) / 100 : BidCents;
}

internal enum Rejection
{
    Blocked,
    Targeting,
    Floor,
    Budget,
    Pacing,
    Frequency,
    Separation,
}

internal readonly record struct Play(int Hour, Screen Screen, Campaign Campaign, int Audience, long Cost);

/// <summary>One campaign's day.</summary>
internal sealed class Flight(Campaign campaign)
{
    private readonly int[] rejections = new int[(int)Rejection.Separation + 1];

    public Campaign Campaign => campaign;
    public int Rate { get; set; } = Pacer.FullRate;
    public int Plays { get; private set; }
    public int Audience { get; private set; }
    public long Spent { get; private set; }
    public IReadOnlyList<int> Rejections => rejections;

    public bool CanAfford(long cost) => Spent + cost <= campaign.Budget;

    public void Record(in Play play)
    {
        Plays++;
        Audience += play.Audience;
        Spent += play.Cost;
    }

    public void Record(Rejection reason) => rejections[(int)reason]++;
}

/// <summary>What has played on one screen today.</summary>
internal sealed class ScreenHistory
{
    /// <summary>How many plays keep a competitor away.</summary>
    private const int Separation = 3;

    private readonly Dictionary<int, int> playsByCampaign = [];
    /// <summary>Latest first.</summary>
    private readonly List<Campaign> recent = [];

    public int PlaysOf(Campaign campaign) => playsByCampaign.GetValueOrDefault(campaign.Id);

    public bool IsSeparate(Campaign campaign)
    {
        for (var ago = 0; ago < recent.Count; ago++)
        {
            var played = recent[ago];
            if (played.Category == campaign.Category && (played.Advertiser != campaign.Advertiser || ago == 0)) return false;
        }
        return true;
    }

    public void Record(Campaign campaign)
    {
        playsByCampaign[campaign.Id] = PlaysOf(campaign) + 1;
        if (recent.Count == Separation) recent.RemoveAt(Separation - 1);
        recent.Insert(0, campaign);
    }
}

/// <summary>Finds the flights that target a country and venue, in the order of their ids.</summary>
internal sealed class TargetingIndex
{
    private readonly Dictionary<string, Dictionary<string, List<Flight>>> byCountry = [];

    public TargetingIndex(IEnumerable<Flight> flights)
    {
        foreach (var flight in flights)
        {
            foreach (var country in flight.Campaign.Countries)
            {
                if (!byCountry.TryGetValue(country, out var byVenue)) byCountry[country] = byVenue = [];
                foreach (var venue in flight.Campaign.Venues)
                {
                    if (!byVenue.TryGetValue(venue, out var found)) byVenue[venue] = found = [];
                    found.Add(flight);
                }
            }
        }
    }

    public List<Flight> Find(Screen screen) =>
        byCountry.TryGetValue(screen.Country, out var byVenue) && byVenue.TryGetValue(screen.Venue, out var found) ? found : [];
}

/// <summary>Holds back campaigns that spend faster than the day passes.</summary>
internal sealed class Pacer(uint seed)
{
    /// <summary>A rate is out of this many.</summary>
    public const int FullRate = 1000;
    private const int Interval = 900;

    private readonly Rng rng = new(seed);
    private int nextReview = Interval;

    public bool Admits(Flight flight) => rng.Below(FullRate) < flight.Rate;

    public void Review(int second, Flight[] flights)
    {
        for (; second >= nextReview; nextReview += Interval)
        {
            foreach (var flight in flights)
            {
                var isAhead = flight.Spent * Day.Seconds > flight.Campaign.Budget * nextReview;
                flight.Rate = isAhead ? Math.Max(10, flight.Rate * 8 / 10) : Math.Min(FullRate, flight.Rate * 11 / 10 + 1);
            }
        }
    }
}

internal sealed class AdServer
{
    private readonly record struct Bid(Flight Flight, int Cents);

    private readonly TargetingIndex index;
    private readonly Pacer pacer;
    private readonly ScreenHistory[] histories;

    public AdServer(Campaign[] campaigns, int screens, int weekday, uint seed)
    {
        Flights = Array.ConvertAll(campaigns, campaign => new Flight(campaign));
        index = new TargetingIndex(Flights.Where(flight => flight.Campaign.RunsOn(weekday)));
        pacer = new Pacer(seed);
        histories = new ScreenHistory[screens];
        for (var n = 0; n < screens; n++) histories[n] = new ScreenHistory();
    }

    public Flight[] Flights { get; }

    /// <summary>Sells one slot, if anybody wants it. Requests must arrive in order of time.</summary>
    public Play? Serve(in Request request)
    {
        var (second, hour, screen, audience) = request;
        var history = histories[screen.Id - 1];
        pacer.Review(second, Flights);

        var bids = new List<Bid>();
        foreach (var flight in index.Find(screen))
        {
            var cents = flight.Campaign.BidAt(hour);
            if (FindRejection(flight, cents, request, history) is { } reason) flight.Record(reason);
            else bids.Add(new Bid(flight, cents));
        }
        if (bids.Count == 0) return null;

        var (winner, priceCents) = RunAuction(bids, screen.FloorCents);
        var play = new Play(hour, screen, winner.Campaign, audience, (long)priceCents * audience);
        winner.Record(play);
        history.Record(winner.Campaign);
        return play;
    }

    private Rejection? FindRejection(Flight flight, int bidCents, in Request request, ScreenHistory history)
    {
        var campaign = flight.Campaign;
        var screen = request.Screen;
        if ((screen.BlockedCategories >> campaign.Category & 1) == 1) return Rejection.Blocked;
        if (!campaign.Rule.Matches(request)) return Rejection.Targeting;
        if (bidCents < screen.FloorCents) return Rejection.Floor;
        if (!flight.CanAfford((long)bidCents * request.Audience)) return Rejection.Budget;
        if (!pacer.Admits(flight)) return Rejection.Pacing;
        if (history.PlaysOf(campaign) >= campaign.CapPerScreen) return Rejection.Frequency;
        if (!history.IsSeparate(campaign)) return Rejection.Separation;
        return null;
    }

    /// <summary>The winner and the CPM it pays.</summary>
    private static (Flight Winner, int PriceCents) RunAuction(List<Bid> bids, int floorCents)
    {
        var best = bids[0];
        var runnerUpCents = 0;
        for (var n = 1; n < bids.Count; n++)
        {
            // Bids come in id order, so the lower id keeps a tie.
            if (bids[n].Cents > best.Cents)
            {
                runnerUpCents = best.Cents;
                best = bids[n];
            }
            else
            {
                runnerUpCents = Math.Max(runnerUpCents, bids[n].Cents);
            }
        }
        return (best.Flight, Math.Min(best.Cents, Math.Max(floorCents, runnerUpCents + 1)));
    }
}

internal static class Day
{
    public const int Seconds = 86_400;
    public const int Requests = 60_000;

    public static Report Simulate(Site[] sites, Campaign[] campaigns, int day)
    {
        var weekday = day % 7;
        var rng = new Rng((uint)day);
        var server = new AdServer(campaigns, sites.Length, weekday, (uint)day + 1000);
        var requestsByHour = new int[24];
        var log = new List<Play>();
        var closed = 0;
        for (var n = 0; n < Requests; n++)
        {
            var second = (int)((long)n * Seconds / Requests);
            var hour = second / 3600;
            var (screen, hourly) = sites[rng.Below(sites.Length)];
            if (hour < screen.OpenHour || hour >= screen.CloseHour)
            {
                closed++;
                continue;
            }
            requestsByHour[hour]++;
            var audience = 1 + hourly[weekday * 24 + hour] / 60;
            if (server.Serve(new Request(second, hour, screen, audience)) is { } play) log.Add(play);
        }
        return new Report(log, server.Flights, requestsByHour, closed);
    }
}

internal sealed class CountryLine
{
    public int Plays { get; private set; }
    public int Audience { get; private set; }
    public long Spent { get; private set; }

    public void Add(in Play play)
    {
        Plays++;
        Audience += play.Audience;
        Spent += play.Cost;
    }
}

internal sealed class AdvertiserLine
{
    private readonly HashSet<int> screens = [];

    public int Plays { get; private set; }
    public long Spent { get; private set; }
    public int Screens => screens.Count;

    public void Add(in Play play)
    {
        Plays++;
        Spent += play.Cost;
        screens.Add(play.Screen.Id);
    }
}

internal sealed class Report
{
    private readonly int closed;
    private readonly int unsold;
    private readonly int[] requestsByHour;
    private readonly int[] playsByHour = new int[24];
    private readonly KeyValuePair<string, CountryLine>[] countries;
    private readonly KeyValuePair<int, AdvertiserLine>[] advertisers;
    private readonly Flight[] flights;

    public Report(List<Play> log, Flight[] flights, int[] requestsByHour, int closed)
    {
        var byCountry = new Dictionary<string, CountryLine>();
        var byAdvertiser = new Dictionary<int, AdvertiserLine>();
        foreach (var play in log)
        {
            playsByHour[play.Hour]++;

            if (!byCountry.TryGetValue(play.Screen.Country, out var country)) byCountry[play.Screen.Country] = country = new CountryLine();
            country.Add(play);

            var id = play.Campaign.Advertiser;
            if (!byAdvertiser.TryGetValue(id, out var advertiser)) byAdvertiser[id] = advertiser = new AdvertiserLine();
            advertiser.Add(play);
        }
        this.closed = closed;
        unsold = Day.Requests - closed - log.Count;
        this.requestsByHour = requestsByHour;
        countries = [.. byCountry.OrderBy(entry => entry.Key, StringComparer.Ordinal)];
        advertisers = [.. byAdvertiser.OrderByDescending(entry => entry.Value.Spent).ThenBy(entry => entry.Key)];
        this.flights = [.. flights.OrderByDescending(flight => flight.Spent).ThenBy(flight => flight.Campaign.Id)];
    }

    public void AddTo(Hash hash)
    {
        hash.AddInt(closed);
        hash.AddInt(unsold);
        foreach (var (requests, plays) in requestsByHour.Zip(playsByHour))
        {
            hash.AddInt(requests);
            hash.AddInt(plays);
            hash.AddFloat(Ratio(plays, requests));
        }
        foreach (var (country, line) in countries)
        {
            hash.AddString(country);
            hash.AddInt(line.Plays);
            hash.AddInt(line.Audience);
            hash.AddInt(line.Spent);
        }
        foreach (var (advertiser, line) in advertisers)
        {
            hash.AddInt(advertiser);
            hash.AddInt(line.Plays);
            hash.AddInt(line.Spent);
            hash.AddInt(line.Screens);
        }
        foreach (var flight in flights)
        {
            hash.AddInt(flight.Campaign.Id);
            hash.AddInt(flight.Plays);
            hash.AddInt(flight.Audience);
            hash.AddInt(flight.Spent);
            hash.AddFloat(Ratio(flight.Spent, flight.Campaign.Budget));
            hash.AddFloat(Ratio(flight.Spent, flight.Audience));
            foreach (var count in flight.Rejections) hash.AddInt(count);
        }
    }

    private static double Ratio(long part, long whole) => whole == 0 ? 0 : (double)part / whole;
}
