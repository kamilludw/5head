import java.util.ArrayList;
import java.util.List;
import lib.Rng;

/** @param hours opening hours per weekday, Monday first, in local minutes of the day; they may end after midnight */
record Screen(Zone zone, List<List<Interval>> hours) {
    private static final List<Zone> ZONES = List.of(Zone.values());

    static Screen draw(Rng rng) {
        var zone = ZONES.get(rng.below(ZONES.size()));
        int style = rng.below(5);
        var hours = new ArrayList<List<Interval>>(7);
        for (int weekday = 0; weekday < 7; weekday++) hours.add(drawDay(rng, style));
        return new Screen(zone, hours);
    }

    private static List<Interval> drawDay(Rng rng, int style) {
        if (style == 0) return List.of(new Interval(0, Calendar.MINUTES_PER_DAY));
        if (rng.below(8) == 0) return List.of();
        int from = 15 * (20 + rng.below(24));
        int to = 15 * (72 + rng.below(36));
        if (style != 4) return List.of(new Interval(from, to));
        int lunch = 15 * (48 + rng.below(8));
        int back = lunch + 15 * (1 + rng.below(6));
        return List.of(new Interval(from, lunch), new Interval(back, to));
    }

    /**
     * When it is open, in UTC.
     *
     * @param exceptions when it is closed all the same, in local time
     */
    List<Interval> availability(List<Interval> exceptions, Window window) {
        var locals = new ArrayList<Interval>();
        for (int d = 0; d < Window.DAYS; d++) {
            for (var period : hours.get(d % 7)) locals.add(period.onDay(window.start() + d));
        }
        return Intervals.subtract(zone.toUtc(locals, window.summer()), zone.toUtc(exceptions, window.summer()));
    }
}
