using FiveHead;

const int Campaigns = 16;

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < Campaigns; n++)
    {
        var campaign = Campaign.Draw(rng);
        var forecast = campaign.Forecast(rng);
        hash.AddInt(campaign.Goal);
        foreach (var plays in forecast.WeeklyPercentiles.SelectMany(week => week)) hash.AddInt(plays);
        hash.AddInt(forecast.OnGoal);
        hash.AddInt(forecast.FinishingDays);
        hash.AddFloat(forecast.Mean);
        hash.AddFloat(forecast.Deviation);
    }
    return hash.Value;
});

/// <param name="Weekly">Plays delivered by the end of each week.</param>
/// <param name="FinishedOn">The day on which the goal was reached, from 1.</param>
internal sealed record DeliveryPath(int[] Weekly, int? FinishedOn);

internal sealed record Forecast(List<int[]> WeeklyPercentiles, int OnGoal, int FinishingDays, double Mean, double Deviation);

/// <param name="Breaks">Ad breaks on offer on an average day.</param>
internal sealed record Campaign(int Days, double Breaks, double WinRate, double OutageRate, int Goal, int DailyCap)
{
    private const int Paths = 1000;
    private static readonly double[] Weekdays = [0.9, 0.95, 1, 1.05, 1.2, 1.1, 0.8];
    private static readonly int[] Percentiles = [10, 50, 90];

    public static Campaign Draw(Rng rng)
    {
        var days = 7 * (1 + rng.Below(4));
        var breaks = 6 + rng.Float() * 20;
        var winRate = 0.2 + rng.Float() * 0.4;
        var outageRate = rng.Float() * 0.05;
        var ambition = 0.8 + rng.Float() * 0.3;
        var goal = (int)(days * breaks * winRate * ambition);
        return new Campaign(days, breaks, winRate, outageRate, goal, (int)Math.Ceiling(goal * 1.5 / days));
    }

    public Forecast Forecast(Rng rng)
    {
        var paths = new DeliveryPath[Paths];
        for (var n = 0; n < Paths; n++) paths[n] = Simulate(rng);

        var weeklyPercentiles = new List<int[]>();
        for (var week = 0; week < Days / 7; week++)
        {
            var sorted = Array.ConvertAll(paths, path => path.Weekly[week]);
            Array.Sort(sorted);
            weeklyPercentiles.Add(Array.ConvertAll(Percentiles, percentile => sorted[Paths * percentile / 100 - 1]));
        }

        var mean = (double)paths.Sum(path => path.Weekly[^1]) / Paths;
        var squares = 0.0;
        foreach (var path in paths)
        {
            var deviation = path.Weekly[^1] - mean;
            squares += deviation * deviation;
        }
        return new Forecast(
            weeklyPercentiles, paths.Count(path => path.FinishedOn is not null), paths.Sum(path => path.FinishedOn ?? 0),
            mean, Math.Sqrt(squares / Paths));
    }

    private DeliveryPath Simulate(Rng rng)
    {
        var demand = 0.75 + rng.Float() * 0.5;
        var weekly = new int[Days / 7];
        int? finishedOn = null;
        var delivered = 0;
        for (var day = 0; day < Days; day++)
        {
            if (delivered < Goal)
            {
                var outage = rng.Float() < OutageRate;
                var mean = Breaks * Weekdays[day % 7] * demand;
                var offered = Draws.Poisson(rng, outage ? mean * 0.25 : mean);
                var isBehind = delivered * Days < Goal * day;
                var won = Draws.Binomial(rng, offered, isBehind ? Math.Min(0.95, WinRate * 1.3) : WinRate);
                delivered += Math.Min(Math.Min(won, DailyCap), Goal - delivered);
                if (delivered == Goal) finishedOn = day + 1;
            }
            if (day % 7 == 6) weekly[day / 7] = delivered;
        }
        return new DeliveryPath(weekly, finishedOn);
    }
}

internal static class Draws
{
    public static int Poisson(Rng rng, double mean)
    {
        var limit = Maths.Exp(-mean);
        var product = rng.Float();
        var count = 0;
        while (product > limit)
        {
            product *= rng.Float();
            count++;
        }
        return count;
    }

    /// <summary>The number of successes in <paramref name="n"/> trials, by inversion.</summary>
    public static int Binomial(Rng rng, int n, double p)
    {
        var odds = p / (1 - p);
        var chance = Power(1 - p, n);
        var u = rng.Float();
        var successes = 0;
        while (u > chance && successes < n)
        {
            u -= chance;
            successes++;
            chance *= (n + 1) * odds / successes - odds;
        }
        return successes;
    }

    private static double Power(double number, int exponent)
    {
        var result = 1.0;
        for (var n = exponent; n > 0; n /= 2)
        {
            if (n % 2 == 1) result *= number;
            number *= number;
        }
        return result;
    }
}
