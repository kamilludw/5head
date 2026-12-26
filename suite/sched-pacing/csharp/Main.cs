using FiveHead;

const int Campaigns = 120;

var pool = Pool.Make(650, 4);
var forecasts = pool.Select(Forecast.Of).ToArray();
var networkForecast = Enumerable.Range(0, 168).Select(hour => forecasts.Sum(forecast => forecast.Hours[hour])).ToArray();

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    var campaigns = new Campaign[Campaigns];
    for (var c = 0; c < campaigns.Length; c++) campaigns[c] = Campaign.Draw(rng, pool, forecasts);
    var network = new Network(pool, forecasts, campaigns);
    for (var day = 0; day < Campaign.FlightDays; day++)
    {
        network.Replan(day);
        var today = networkForecast.AsSpan(day % 7 * 24, 24);
        var wholeDay = 0;
        foreach (var expected in today) wholeDay += expected;
        var soFar = 0;
        for (var h = 0; h < 24; h++)
        {
            var hour = day * 24 + h;
            network.Disturb(rng, hour);
            network.Serve(hour);
            soFar += today[h];
            network.Steer(day, (double)soFar / wholeDay);
        }
        foreach (var c in campaigns)
        {
            if (!c.IsInFlight(day)) continue;
            c.Served += c.ServedToday;
            hash.AddInt(c.Served);
            hash.AddFloat(c.Rate);
        }
    }
    foreach (var c in campaigns)
    {
        hash.AddInt(c.Goal);
        hash.AddInt(c.Shortfall);
    }
    return hash.Value;
});

/// <summary>What a screen is expected to deliver, by hour of the week and by day of the week.</summary>
internal sealed record Forecast(int[] Hours, int[] Days)
{
    public static Forecast Of(Screen screen)
    {
        var hours = Pool.HourlyImpressions(screen);
        return new Forecast(hours, hours.Chunk(24).Select(day => day.Sum()).ToArray());
    }
}

internal sealed class Campaign
{
    public const int FlightDays = 28;

    private readonly string[] countries;
    private readonly int category;
    private readonly int firstDay;
    private readonly int lastDay;

    public int Goal { get; }
    public int Served { get; set; }

    // The daily replan sets these.
    public double Aim { get; private set; }
    public int ServedToday { get; set; }

    /// <summary>Forecast for today of the screens it can use.</summary>
    public int Reachable { get; set; }
    public double Rate { get; set; } = 1;

    public int Shortfall => Math.Max(Goal - Served, 0);

    private Campaign(string[] countries, int category, int firstDay, int lastDay, int percent, Screen[] pool, Forecast[] forecasts)
    {
        this.countries = countries;
        this.category = category;
        this.firstDay = firstDay;
        this.lastDay = lastDay;
        var supply = 0L;
        for (var s = 0; s < pool.Length; s++)
        {
            if (!MayRun(pool[s])) continue;
            for (var day = firstDay; day <= lastDay; day++) supply += forecasts[s].Days[day % 7];
        }
        Goal = (int)(supply * percent / 100);
    }

    public static Campaign Draw(Rng rng, Screen[] pool, Forecast[] forecasts)
    {
        string[] countries = [Pool.Countries[rng.Below(12)], Pool.Countries[rng.Below(12)], Pool.Countries[rng.Below(12)]];
        var category = rng.Below(Pool.CategoryCount);
        var firstDay = rng.Below(FlightDays - 6);
        var lastDay = firstDay + 6 + rng.Below(FlightDays - 6 - firstDay);
        return new Campaign(countries, category, firstDay, lastDay, 1 + rng.Below(8), pool, forecasts);
    }

    public bool MayRun(Screen screen) => countries.Contains(screen.Country) && (screen.BlockedCategories >> category & 1) == 0;

    public bool IsInFlight(int day) => day >= firstDay && day <= lastDay;

    public void StartDay(int day)
    {
        Aim = (double)Shortfall / (lastDay - day + 1);
        ServedToday = 0;
        Reachable = 0;
        Rate = 1;
    }
}

/// <summary>What a campaign wants from one screen today.</summary>
internal struct Line(Campaign campaign)
{
    public readonly Campaign Campaign = campaign;
    public double Quota;
    public double Asked;
}

/// <summary>Other buyers take <paramref name="Taken"/> of a country's impressions before hour <paramref name="Until"/>.</summary>
internal readonly record struct Spike(int Until, double Taken);

internal sealed class Network(Screen[] pool, Forecast[] forecasts, Campaign[] campaigns)
{
    private const double Gain = 2;
    private const double MaxCorrection = 0.2;
    private const double MinRate = 0.25;
    private const double MaxRate = 4;

    /// <summary>The campaigns that may run on each screen.</summary>
    private readonly Campaign[][] eligible = pool.Select(screen => campaigns.Where(c => c.MayRun(screen)).ToArray()).ToArray();
    private readonly Line[][] lines = new Line[pool.Length][];

    /// <summary>First hour at which each screen is up again.</summary>
    private readonly int[] downUntil = new int[pool.Length];
    private readonly Dictionary<string, Spike> spikes = [];

    public void Disturb(Rng rng, int hour)
    {
        if (rng.Below(2) == 0)
        {
            var screen = rng.Below(pool.Length);
            downUntil[screen] = hour + 4 + rng.Below(60);
        }
        if (rng.Below(24) == 0)
        {
            var country = Pool.Countries[rng.Below(12)];
            var until = hour + 3 + rng.Below(10);
            spikes[country] = new Spike(until, 0.4 + rng.Float() * 0.5);
        }
    }

    public void Replan(int day)
    {
        var weekday = day % 7;
        foreach (var c in campaigns)
        {
            if (c.IsInFlight(day)) c.StartDay(day);
        }
        for (var s = 0; s < lines.Length; s++)
        {
            lines[s] = downUntil[s] > day * 24 ? [] : eligible[s].Where(c => c.Aim > 0 && c.IsInFlight(day)).Select(c => new Line(c)).ToArray();
            foreach (var line in lines[s]) line.Campaign.Reachable += forecasts[s].Days[weekday];
        }
        for (var s = 0; s < lines.Length; s++)
        {
            foreach (ref var line in lines[s].AsSpan())
            {
                line.Quota = line.Campaign.Aim * forecasts[s].Days[weekday] / line.Campaign.Reachable;
            }
        }
    }

    public void Serve(int hour)
    {
        for (var s = 0; s < lines.Length; s++)
        {
            var forecast = forecasts[s];
            double expected = forecast.Hours[hour % 168];
            var wanted = lines[s].AsSpan();
            if (expected == 0 || wanted.IsEmpty || downUntil[s] > hour) continue;
            var supply = expected;
            if (spikes.TryGetValue(pool[s].Country, out var spike) && spike.Until > hour) supply = Math.Floor(expected * (1 - spike.Taken));
            var shareOfDay = expected / forecast.Days[hour / 24 % 7];
            var asked = 0.0;
            foreach (ref var line in wanted)
            {
                line.Asked = line.Quota * shareOfDay * line.Campaign.Rate;
                asked += line.Asked;
            }
            var scale = asked > supply ? supply / asked : 1;
            foreach (ref readonly var line in wanted) line.Campaign.ServedToday += (int)(line.Asked * scale);
        }
    }

    public void Steer(int day, double shareOfDay)
    {
        foreach (var c in campaigns)
        {
            if (c.Aim <= 0 || !c.IsInFlight(day)) continue;
            var behind = (c.Aim * shareOfDay - c.ServedToday) / c.Aim;
            var correction = Math.Clamp(Gain * behind, -MaxCorrection, MaxCorrection);
            c.Rate = Math.Clamp(c.Rate * (1 + correction), MinRate, MaxRate);
        }
    }
}
