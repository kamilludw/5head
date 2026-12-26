import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int SCREENS = 20_000;
static final int HISTORY_DAYS = 168;
static final int WINDOW_DAYS = 112;
static final int FORECAST_DAYS = 14;
static final int THREADS = 4;
static final double TREND_SMOOTHING = 0.02;
static final int[] WEEKDAYS = {95, 100, 100, 105, 120, 110, 70};
static final List<Smoothing> SMOOTHING_PAIRS = List.of(
        new Smoothing(0.1, 0.1), new Smoothing(0.1, 0.3), new Smoothing(0.3, 0.1),
        new Smoothing(0.3, 0.3), new Smoothing(0.5, 0.1), new Smoothing(0.5, 0.3));

record Smoothing(double alpha, double gamma) {}

/** @param days the number of days the model was fitted to */
record Model(double level, double trend, double[] season, int days) {
    /** Fits a model to the values from {@code start} on. */
    static Model fit(int[] history, int start, int days, Smoothing smoothing) {
        double alpha = smoothing.alpha;
        double gamma = smoothing.gamma;
        double level = weekMean(history, start);
        double trend = (weekMean(history, start + 7) - level) / 7;
        var season = new double[7];
        for (int day = 0; day < 7; day++) season[day] = history[start + day] - level;
        for (int day = 7; day < days; day++) {
            double value = history[start + day];
            double seasonal = season[day % 7];
            double before = level;
            level = alpha * (value - seasonal) + (1 - alpha) * (before + trend);
            trend = TREND_SMOOTHING * (level - before) + (1 - TREND_SMOOTHING) * trend;
            season[day % 7] = gamma * (value - level) + (1 - gamma) * seasonal;
        }
        return new Model(level, trend, season, days);
    }

    /** @param ahead 0 for the first day after the ones the model was fitted to */
    double predict(int ahead) {
        return level + (ahead + 1) * trend + season[(days + ahead) % 7];
    }
}

static double weekMean(int[] history, int start) {
    double sum = 0;
    for (int day = start; day < start + 7; day++) sum += history[day];
    return sum / 7;
}

static double testError(int[] history, int start, Smoothing smoothing) {
    var model = Model.fit(history, start, WINDOW_DAYS - FORECAST_DAYS, smoothing);
    double error = 0;
    for (int ahead = 0; ahead < FORECAST_DAYS; ahead++) error += Math.abs(history[start + model.days + ahead] - model.predict(ahead));
    return error;
}

/** Fills in the screen's forecast and returns the index of the smoothing pair it used. */
static int forecastScreen(int[] history, int start, int[] forecasts, int screen) {
    int winner = 0;
    double lowest = Double.POSITIVE_INFINITY;
    for (int pair = 0; pair < SMOOTHING_PAIRS.size(); pair++) {
        double error = testError(history, start, SMOOTHING_PAIRS.get(pair));
        if (error >= lowest) continue;
        winner = pair;
        lowest = error;
    }
    var model = Model.fit(history, start, WINDOW_DAYS, SMOOTHING_PAIRS.get(winner));
    for (int ahead = 0; ahead < FORECAST_DAYS; ahead++) {
        forecasts[screen * FORECAST_DAYS + ahead] = (int) Math.max(0, Math.floor(model.predict(ahead) + 0.5));
    }
    return winner;
}

/** {@code HISTORY_DAYS} values per screen. */
static int[] makeHistory(List<Screen> pool) {
    var history = new int[pool.size() * HISTORY_DAYS];
    for (int s = 0; s < pool.size(); s++) {
        var screen = pool.get(s);
        var rng = new Rng(screen.id());
        int growth = rng.below(5) - 2;
        for (int day = 0; day < HISTORY_DAYS; day++) {
            int noise = 80 + rng.below(41);
            long scaled = (long) screen.weeklyImpressions() * WEEKDAYS[day % 7] * (1000 + growth * day) * noise;
            history[s * HISTORY_DAYS + day] = (int) (scaled / 70_000_000);
        }
    }
    return history;
}

void main(String[] args) {
    var history = makeHistory(Pool.make(SCREENS, 1));
    var forecasts = new int[SCREENS * FORECAST_DAYS];
    var winners = new int[SCREENS];

    try (var threads = Executors.newFixedThreadPool(THREADS)) {
        Bench.run(args, i -> {
            int startDay = i % (HISTORY_DAYS - WINDOW_DAYS);
            var quarters = IntStream.range(0, THREADS).mapToObj(t -> CompletableFuture.runAsync(() -> {
                for (int s = t * SCREENS / THREADS; s < (t + 1) * SCREENS / THREADS; s++) {
                    winners[s] = forecastScreen(history, s * HISTORY_DAYS + startDay, forecasts, s);
                }
            }, threads));
            CompletableFuture.allOf(quarters.toArray(CompletableFuture<?>[]::new)).join();

            var hash = new Hash();
            for (int forecast : forecasts) hash.add(forecast);
            for (int winner : winners) hash.add(winner);
            return hash.value();
        });
    }
}
