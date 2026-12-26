using FiveHead;

const int Screens = 3000;
const int PerIteration = 300;

var histories = Pool.Make(Screens, 6).SelectMany(History.Draw).ToArray();

Bench.Run(args, i =>
{
    var hash = new Hash();
    var first = new Rng((uint)i).Below(Screens);
    for (var n = 0; n < PerIteration; n++)
    {
        var screen = (first + n * 7) % Screens;
        var forecast = Forecast.Make(histories.AsSpan(screen * History.Hours, History.Hours));
        hash.AddInt(forecast.Chosen);
        hash.AddFloat(forecast.Error);
        foreach (var impressions in forecast.Hours) hash.AddFloat(impressions);
    }
    return hash.Value;
});

internal static class History
{
    public const int Week = 168;
    public const int Hours = 6 * Week;

    public static double[] Draw(Screen screen)
    {
        var rng = new Rng((uint)(10_000 + screen.Id));
        var growth = (rng.Float() - 0.3) * 0.05;
        var noise = 0.05 + rng.Float() * 0.25;
        var hourly = Pool.HourlyImpressions(screen);
        var history = new double[Hours];
        for (var t = 0; t < Hours; t++)
        {
            var usual = hourly[t % Week];
            if (usual == 0) continue;
            var impressions = usual * (1 + growth * t / Week) * (1 + noise * DrawNormal(rng));
            history[t] = Math.Max(Math.Floor(impressions + 0.5), 0);
        }
        if (rng.Below(4) == 0)
        {
            var hours = 1 + rng.Below(24);
            var start = rng.Below(Hours);
            history.AsSpan(start, Math.Min(hours, Hours - start)).Clear();
        }
        return history;
    }

    private static double DrawNormal(Rng rng)
    {
        var radius = Math.Sqrt(-2 * Maths.Ln(1 - rng.Float()));
        return radius * Maths.Cos(Math.Tau * rng.Float());
    }
}

internal readonly record struct Smoothing(double Alpha, double Beta, double Gamma);

/// <summary>Holt-Winters with an additive season of a week.</summary>
internal sealed record Model(double Level, double Trend, double[] Season)
{
    private const int Week = History.Week;

    public static Model Fit(ReadOnlySpan<double> history, Smoothing smoothing)
    {
        const double middle = (Week - 1) / 2.0;
        var (alpha, beta, gamma) = smoothing;
        var firstMean = Mean(history[..Week]);
        var trend = (Mean(history[Week..(2 * Week)]) - firstMean) / Week;
        var level = firstMean + trend * middle;
        var season = new double[Week];
        for (var hour = 0; hour < Week; hour++) season[hour] = history[hour] - (firstMean + trend * (hour - middle));

        for (var t = Week; t < history.Length; t++)
        {
            var actual = history[t];
            var previous = level;
            ref var seasonal = ref season[t % Week];
            level = alpha * (actual - seasonal) + (1 - alpha) * (previous + trend);
            trend = beta * (level - previous) + (1 - beta) * trend;
            seasonal = gamma * (actual - level) + (1 - gamma) * seasonal;
        }
        return new Model(level, trend, season);
    }

    public double[] NextWeek()
    {
        var hours = new double[Week];
        for (var hour = 0; hour < Week; hour++) hours[hour] = Math.Max(Level + (hour + 1) * Trend + Season[hour], 0);
        return hours;
    }

    private static double Mean(ReadOnlySpan<double> values)
    {
        var sum = 0.0;
        foreach (var value in values) sum += value;
        return sum / values.Length;
    }
}

internal sealed record Forecast(int Chosen, double Error, double[] Hours)
{
    private const int Training = 5 * History.Week;

    private static readonly Smoothing[] Candidates =
    [
        .. from alpha in new[] { 0.05, 0.2, 0.5 }
           from beta in new[] { 0, 0.01 }
           from gamma in new[] { 0.1, 0.4 }
           select new Smoothing(alpha, beta, gamma),
    ];

    public static Forecast Make(ReadOnlySpan<double> history)
    {
        var training = history[..Training];
        var holdout = history[Training..];
        var chosen = 0;
        var lowest = double.PositiveInfinity;
        for (var i = 0; i < Candidates.Length; i++)
        {
            var error = MeanAbsoluteError(Model.Fit(training, Candidates[i]).NextWeek(), holdout);
            if (error >= lowest) continue;
            chosen = i;
            lowest = error;
        }
        return new Forecast(chosen, lowest, Model.Fit(history, Candidates[chosen]).NextWeek());
    }

    private static double MeanAbsoluteError(double[] forecast, ReadOnlySpan<double> actual)
    {
        var sum = 0.0;
        for (var i = 0; i < forecast.Length; i++) sum += Math.Abs(forecast[i] - actual[i]);
        return sum / forecast.Length;
    }
}
