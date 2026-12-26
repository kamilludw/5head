import java.util.List;
import lib.Pool;
import lib.Rng;
import lib.Screen;

final class Campaign {
    static final int FLIGHT_DAYS = 28;

    private final List<String> countries;
    private final int category;
    private final int firstDay;
    private final int lastDay;
    final int goal;
    int served;

    // The daily replan sets these.
    double aim;
    int servedToday;
    /** Forecast for today of the screens it can use. */
    int reachable;
    double rate = 1;

    private Campaign(List<String> countries, int category, int firstDay, int lastDay, int percent, List<Screen> pool, List<Forecast> forecasts) {
        this.countries = countries;
        this.category = category;
        this.firstDay = firstDay;
        this.lastDay = lastDay;
        long supply = 0;
        for (int s = 0; s < pool.size(); s++) {
            if (!mayRun(pool.get(s))) continue;
            for (int day = firstDay; day <= lastDay; day++) supply += forecasts.get(s).days()[day % 7];
        }
        goal = (int) (supply * percent / 100);
    }

    static Campaign draw(Rng rng, List<Screen> pool, List<Forecast> forecasts) {
        var countries = List.of(Pool.COUNTRIES.get(rng.below(12)), Pool.COUNTRIES.get(rng.below(12)), Pool.COUNTRIES.get(rng.below(12)));
        int category = rng.below(Pool.CATEGORY_COUNT);
        int firstDay = rng.below(FLIGHT_DAYS - 6);
        int lastDay = firstDay + 6 + rng.below(FLIGHT_DAYS - 6 - firstDay);
        return new Campaign(countries, category, firstDay, lastDay, 1 + rng.below(8), pool, forecasts);
    }

    boolean mayRun(Screen screen) {
        return countries.contains(screen.country()) && (screen.blockedCategories() >>> category & 1) == 0;
    }

    boolean isInFlight(int day) {
        return day >= firstDay && day <= lastDay;
    }

    int shortfall() {
        return Math.max(goal - served, 0);
    }

    void startDay(int day) {
        aim = (double) shortfall() / (lastDay - day + 1);
        servedToday = 0;
        reachable = 0;
        rate = 1;
    }
}
