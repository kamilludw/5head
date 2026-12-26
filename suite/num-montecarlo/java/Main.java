import java.util.ArrayList;
import java.util.List;
import java.util.OptionalInt;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Rng;

static final int CAMPAIGNS = 16;
static final int PATHS = 1000;
static final double[] WEEKDAYS = {0.9, 0.95, 1, 1.05, 1.2, 1.1, 0.8};
static final int[] PERCENTILES = {10, 50, 90};

/**
 * @param weekly plays delivered by the end of each week
 * @param finishedOn the day on which the goal was reached, from 1
 */
record Path(int[] weekly, OptionalInt finishedOn) {
    int delivered() {
        return weekly[weekly.length - 1];
    }
}

record Forecast(List<int[]> weeklyPercentiles, int onGoal, int finishingDays, double mean, double deviation) {}

/** @param breaks ad breaks on offer on an average day */
record Campaign(int days, double breaks, double winRate, double outageRate, int goal, int dailyCap) {
    static Campaign draw(Rng rng) {
        int days = 7 * (1 + rng.below(4));
        double breaks = 6 + rng.nextFloat() * 20;
        double winRate = 0.2 + rng.nextFloat() * 0.4;
        double outageRate = rng.nextFloat() * 0.05;
        double ambition = 0.8 + rng.nextFloat() * 0.3;
        int goal = (int) (days * breaks * winRate * ambition);
        return new Campaign(days, breaks, winRate, outageRate, goal, (int) Math.ceil(goal * 1.5 / days));
    }

    Forecast forecast(Rng rng) {
        var paths = Stream.generate(() -> simulate(rng)).limit(PATHS).toList();

        var weeklyPercentiles = new ArrayList<int[]>();
        for (int w = 0; w < days / 7; w++) {
            int week = w;
            var sorted = paths.stream().mapToInt(path -> path.weekly[week]).sorted().toArray();
            weeklyPercentiles.add(IntStream.of(PERCENTILES).map(percentile -> sorted[PATHS * percentile / 100 - 1]).toArray());
        }

        double mean = (double) paths.stream().mapToInt(Path::delivered).sum() / PATHS;
        double squares = 0;
        for (var path : paths) {
            double deviation = path.delivered() - mean;
            squares += deviation * deviation;
        }
        var finishingDays = paths.stream().flatMapToInt(path -> path.finishedOn.stream()).summaryStatistics();
        return new Forecast(weeklyPercentiles, (int) finishingDays.getCount(), (int) finishingDays.getSum(), mean, Math.sqrt(squares / PATHS));
    }

    private Path simulate(Rng rng) {
        double demand = 0.75 + rng.nextFloat() * 0.5;
        var weekly = new int[days / 7];
        var finishedOn = OptionalInt.empty();
        int delivered = 0;
        for (int day = 0; day < days; day++) {
            if (delivered < goal) {
                boolean outage = rng.nextFloat() < outageRate;
                double mean = breaks * WEEKDAYS[day % 7] * demand;
                int offered = poisson(rng, outage ? mean * 0.25 : mean);
                boolean isBehind = delivered * days < goal * day;
                int won = binomial(rng, offered, isBehind ? Math.min(0.95, winRate * 1.3) : winRate);
                delivered += Math.min(Math.min(won, dailyCap), goal - delivered);
                if (delivered == goal) finishedOn = OptionalInt.of(day + 1);
            }
            if (day % 7 == 6) weekly[day / 7] = delivered;
        }
        return new Path(weekly, finishedOn);
    }
}

static int poisson(Rng rng, double mean) {
    double limit = Maths.exp(-mean);
    double product = rng.nextFloat();
    int count = 0;
    while (product > limit) {
        product *= rng.nextFloat();
        count++;
    }
    return count;
}

/** The number of successes in {@code n} trials, by inversion. */
static int binomial(Rng rng, int n, double p) {
    double odds = p / (1 - p);
    double chance = power(1 - p, n);
    double u = rng.nextFloat();
    int successes = 0;
    while (u > chance && successes < n) {
        u -= chance;
        successes++;
        chance *= (n + 1) * odds / successes - odds;
    }
    return successes;
}

static double power(double base, int exponent) {
    double result = 1;
    double square = base;
    for (int n = exponent; n > 0; n /= 2) {
        if (n % 2 == 1) result *= square;
        square *= square;
    }
    return result;
}

void main(String[] args) {
    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < CAMPAIGNS; n++) {
            var campaign = Campaign.draw(rng);
            var forecast = campaign.forecast(rng);
            hash.add(campaign.goal);
            for (var week : forecast.weeklyPercentiles) {
                for (int plays : week) hash.add(plays);
            }
            hash.add(forecast.onGoal);
            hash.add(forecast.finishingDays);
            hash.addFloat(forecast.mean);
            hash.addFloat(forecast.deviation);
        }
        return hash.value();
    });
}
