import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int SCREENS = 3000;
static final int PER_ITERATION = 300;
static final int WEEK = 168;
static final int HISTORY = 6 * WEEK;
static final int TRAINING = 5 * WEEK;

record Smoothing(double alpha, double beta, double gamma) {}

record Forecast(int chosen, double error, double[] hours) {}

static final List<Smoothing> CANDIDATES = makeCandidates();

static List<Smoothing> makeCandidates() {
    var candidates = new ArrayList<Smoothing>();
    for (double alpha : new double[] {0.05, 0.2, 0.5}) {
        for (double beta : new double[] {0, 0.01}) {
            for (double gamma : new double[] {0.1, 0.4}) candidates.add(new Smoothing(alpha, beta, gamma));
        }
    }
    return candidates;
}

static double mean(double[] values, int from, int to) {
    double sum = 0;
    for (int i = from; i < to; i++) sum += values[i];
    return sum / (to - from);
}

/** Holt-Winters with an additive season of a week. */
record Model(double level, double trend, double[] season) {
    /** Fits the {@code hours} from {@code start}. */
    static Model fit(double[] histories, int start, int hours, Smoothing smoothing) {
        double alpha = smoothing.alpha();
        double beta = smoothing.beta();
        double gamma = smoothing.gamma();
        double middle = (WEEK - 1) / 2.0;
        double firstMean = mean(histories, start, start + WEEK);
        double trend = (mean(histories, start + WEEK, start + 2 * WEEK) - firstMean) / WEEK;
        double level = firstMean + trend * middle;
        var season = new double[WEEK];
        for (int hour = 0; hour < WEEK; hour++) season[hour] = histories[start + hour] - (firstMean + trend * (hour - middle));

        for (int t = WEEK; t < hours; t++) {
            int hour = t % WEEK;
            double actual = histories[start + t];
            double previous = level;
            level = alpha * (actual - season[hour]) + (1 - alpha) * (previous + trend);
            trend = beta * (level - previous) + (1 - beta) * trend;
            season[hour] = gamma * (actual - level) + (1 - gamma) * season[hour];
        }
        return new Model(level, trend, season);
    }

    double[] nextWeek() {
        var hours = new double[WEEK];
        for (int hour = 0; hour < WEEK; hour++) hours[hour] = Math.max(level + (hour + 1) * trend + season[hour], 0);
        return hours;
    }
}

/** Compares with the hours from {@code start}. */
static double meanAbsoluteError(double[] forecast, double[] histories, int start) {
    double sum = 0;
    for (int i = 0; i < forecast.length; i++) sum += Math.abs(forecast[i] - histories[start + i]);
    return sum / forecast.length;
}

static Forecast forecast(double[] histories, int start) {
    int chosen = 0;
    double lowest = Double.POSITIVE_INFINITY;
    for (int i = 0; i < CANDIDATES.size(); i++) {
        var model = Model.fit(histories, start, TRAINING, CANDIDATES.get(i));
        double error = meanAbsoluteError(model.nextWeek(), histories, start + TRAINING);
        if (error < lowest) {
            chosen = i;
            lowest = error;
        }
    }
    return new Forecast(chosen, lowest, Model.fit(histories, start, HISTORY, CANDIDATES.get(chosen)).nextWeek());
}

static double drawNormal(Rng rng) {
    double radius = Math.sqrt(-2 * Maths.ln(1 - rng.nextFloat()));
    return radius * Maths.cos(Math.TAU * rng.nextFloat());
}

static double[] drawHistory(Screen screen) {
    var rng = new Rng(10_000 + screen.id());
    double growth = (rng.nextFloat() - 0.3) * 0.05;
    double noise = 0.05 + rng.nextFloat() * 0.25;
    int[] hourly = screen.hourlyImpressions();
    var history = new double[HISTORY];
    for (int t = 0; t < HISTORY; t++) {
        int usual = hourly[t % WEEK];
        if (usual == 0) continue;
        double impressions = usual * (1 + growth * t / WEEK) * (1 + noise * drawNormal(rng));
        history[t] = Math.max(Math.floor(impressions + 0.5), 0);
    }
    if (rng.below(4) == 0) {
        int hours = 1 + rng.below(24);
        int start = rng.below(HISTORY);
        Arrays.fill(history, start, Math.min(start + hours, HISTORY), 0);
    }
    return history;
}

void main(String[] args) {
    double[] histories = Pool.make(SCREENS, 6).stream().flatMapToDouble(screen -> Arrays.stream(drawHistory(screen))).toArray();

    Bench.run(args, i -> {
        var hash = new Hash();
        int first = new Rng(i).below(SCREENS);
        for (int n = 0; n < PER_ITERATION; n++) {
            int screen = (first + n * 7) % SCREENS;
            var forecast = forecast(histories, screen * HISTORY);
            hash.add(forecast.chosen());
            hash.addFloat(forecast.error());
            for (double impressions : forecast.hours()) hash.addFloat(impressions);
        }
        return hash.value();
    });
}
