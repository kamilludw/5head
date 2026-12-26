import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import lib.Pool;
import lib.Rng;
import lib.Screen;

final class Network {
    private static final double GAIN = 2;
    private static final double MAX_CORRECTION = 0.2;
    private static final double MIN_RATE = 0.25;
    private static final double MAX_RATE = 4;

    /** What a campaign wants from one screen today. */
    private static final class Line {
        final Campaign campaign;
        double quota;
        double asked;

        Line(Campaign campaign) {
            this.campaign = campaign;
        }
    }

    /** Other buyers take {@code taken} of a country's impressions before hour {@code until}. */
    private record Spike(int until, double taken) {}

    private final List<Screen> pool;
    private final List<Forecast> forecasts;
    private final List<Campaign> campaigns;
    /** The campaigns that may run on each screen. */
    private final List<List<Campaign>> eligible;
    /** For each screen. */
    private final List<List<Line>> lines = new ArrayList<>();
    /** First hour at which each screen is up again. */
    private final int[] downUntil;
    private final Map<String, Spike> spikes = new HashMap<>();

    Network(List<Screen> pool, List<Forecast> forecasts, List<Campaign> campaigns) {
        this.pool = pool;
        this.forecasts = forecasts;
        this.campaigns = campaigns;
        eligible = pool.stream().map(screen -> campaigns.stream().filter(c -> c.mayRun(screen)).toList()).toList();
        downUntil = new int[pool.size()];
    }

    void disturb(Rng rng, int hour) {
        if (rng.below(2) == 0) {
            int screen = rng.below(pool.size());
            downUntil[screen] = hour + 4 + rng.below(60);
        }
        if (rng.below(24) == 0) {
            String country = Pool.COUNTRIES.get(rng.below(12));
            int until = hour + 3 + rng.below(10);
            spikes.put(country, new Spike(until, 0.4 + rng.nextFloat() * 0.5));
        }
    }

    void replan(int day) {
        int weekday = day % 7;
        for (var c : campaigns) {
            if (c.isInFlight(day)) c.startDay(day);
        }
        lines.clear();
        for (int s = 0; s < pool.size(); s++) {
            var wanted = new ArrayList<Line>();
            lines.add(wanted);
            if (downUntil[s] > day * 24) continue;
            for (var c : eligible.get(s)) {
                if (c.aim <= 0 || !c.isInFlight(day)) continue;
                wanted.add(new Line(c));
                c.reachable += forecasts.get(s).days()[weekday];
            }
        }
        for (int s = 0; s < pool.size(); s++) {
            int expected = forecasts.get(s).days()[weekday];
            for (var line : lines.get(s)) line.quota = line.campaign.aim * expected / line.campaign.reachable;
        }
    }

    void serve(int hour) {
        for (int s = 0; s < pool.size(); s++) {
            var forecast = forecasts.get(s);
            double expected = forecast.hours()[hour % 168];
            var wanted = lines.get(s);
            if (expected == 0 || wanted.isEmpty() || downUntil[s] > hour) continue;
            var spike = spikes.get(pool.get(s).country());
            double supply = spike != null && spike.until() > hour ? Math.floor(expected * (1 - spike.taken())) : expected;
            double shareOfDay = expected / forecast.days()[hour / 24 % 7];
            double asked = 0;
            for (var line : wanted) {
                line.asked = line.quota * shareOfDay * line.campaign.rate;
                asked += line.asked;
            }
            double scale = asked > supply ? supply / asked : 1;
            for (var line : wanted) line.campaign.servedToday += (int) (line.asked * scale);
        }
    }

    void steer(int day, double shareOfDay) {
        for (var c : campaigns) {
            if (c.aim <= 0 || !c.isInFlight(day)) continue;
            double behind = (c.aim * shareOfDay - c.servedToday) / c.aim;
            double correction = Math.clamp(GAIN * behind, -MAX_CORRECTION, MAX_CORRECTION);
            c.rate = Math.clamp(c.rate * (1 + correction), MIN_RATE, MAX_RATE);
        }
    }
}
