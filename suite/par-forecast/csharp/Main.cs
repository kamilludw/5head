using FiveHead;

const int Screens = 20_000;
const int HistoryDays = 168;
const int WindowDays = 112;
const int ForecastDays = 14;
const int Threads = 4;

var history = MakeHistory(Pool.Make(Screens, 1));
var forecasts = new int[Screens * ForecastDays];
var winners = new int[Screens];

Bench.Run(args, i =>
{
    var startDay = i % (HistoryDays - WindowDays);
    Parallel.For(0, Threads, t =>
    {
        for (var s = t * Screens / Threads; s < (t + 1) * Screens / Threads; s++)
        {
            var window = history.AsSpan(s * HistoryDays + startDay, WindowDays);
            winners[s] = ForecastScreen(window, forecasts.AsSpan(s * ForecastDays, ForecastDays));
        }
    });

    var hash = new Hash();
    foreach (var forecast in forecasts) hash.AddInt(forecast);
    foreach (var winner in winners) hash.AddInt(winner);
    return hash.Value;
});

// HistoryDays values per screen.
static int[] MakeHistory(Screen[] pool)
{
    ReadOnlySpan<int> weekdays = [95, 100, 100, 105, 120, 110, 70];
    var history = new int[pool.Length * HistoryDays];
    foreach (var (s, screen) in pool.Index())
    {
        var rng = new Rng((uint)screen.Id);
        var growth = rng.Below(5) - 2;
        for (var day = 0; day < HistoryDays; day++)
        {
            var noise = 80 + rng.Below(41);
            var scaled = (long)screen.WeeklyImpressions * weekdays[day % 7] * (1000 + growth * day) * noise;
            history[s * HistoryDays + day] = (int)(scaled / 70_000_000);
        }
    }
    return history;
}

// Fills the forecast and returns the index of the smoothing pair it used.
static int ForecastScreen(ReadOnlySpan<int> window, Span<int> forecast)
{
    var winner = 0;
    var lowest = double.PositiveInfinity;
    for (var pair = 0; pair < Smoothing.Pairs.Length; pair++)
    {
        var error = TestError(window, Smoothing.Pairs[pair]);
        if (error >= lowest) continue;
        winner = pair;
        lowest = error;
    }
    var model = Model.Fit(window, Smoothing.Pairs[winner]);
    for (var ahead = 0; ahead < forecast.Length; ahead++) forecast[ahead] = (int)Math.Max(0, Math.Floor(model.Predict(ahead) + 0.5));
    return winner;
}

static double TestError(ReadOnlySpan<int> window, Smoothing smoothing)
{
    var model = Model.Fit(window[..^ForecastDays], smoothing);
    var test = window[^ForecastDays..];
    var error = 0.0;
    for (var ahead = 0; ahead < test.Length; ahead++) error += Math.Abs(test[ahead] - model.Predict(ahead));
    return error;
}

internal readonly record struct Smoothing(double Alpha, double Gamma)
{
    public static readonly Smoothing[] Pairs = [new(0.1, 0.1), new(0.1, 0.3), new(0.3, 0.1), new(0.3, 0.3), new(0.5, 0.1), new(0.5, 0.3)];
}

/// <param name="Days">The number of days the model was fitted to.</param>
internal readonly record struct Model(double Level, double Trend, double[] Season, int Days)
{
    private const double TrendSmoothing = 0.02;

    public static Model Fit(ReadOnlySpan<int> values, Smoothing smoothing)
    {
        var (alpha, gamma) = smoothing;
        var level = Mean(values[..7]);
        var trend = (Mean(values[7..14]) - level) / 7;
        var season = new double[7];
        for (var day = 0; day < season.Length; day++) season[day] = values[day] - level;
        for (var day = 7; day < values.Length; day++)
        {
            double value = values[day];
            var seasonal = season[day % 7];
            var before = level;
            level = alpha * (value - seasonal) + (1 - alpha) * (before + trend);
            trend = TrendSmoothing * (level - before) + (1 - TrendSmoothing) * trend;
            season[day % 7] = gamma * (value - level) + (1 - gamma) * seasonal;
        }
        return new Model(level, trend, season, values.Length);
    }

    /// <param name="ahead">0 for the first day after the ones the model was fitted to.</param>
    public double Predict(int ahead) => Level + (ahead + 1) * Trend + Season[(Days + ahead) % 7];

    private static double Mean(ReadOnlySpan<int> values)
    {
        var sum = 0.0;
        foreach (var value in values) sum += value;
        return sum / values.Length;
    }
}
