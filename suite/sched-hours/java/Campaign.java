import java.util.ArrayList;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import lib.Rng;

/**
 * It runs on every {@code step}th screen, from {@code offset} on.
 *
 * @param endDay exclusive
 * @param weekdays bit 0 is Monday
 */
record Campaign(int firstDay, int endDay, int weekdays, List<Interval> dayparts, int step, int offset) {
    static Campaign draw(Rng rng, Window window) {
        int first = rng.below(14);
        int firstDay = window.start() + first;
        int endDay = firstDay + 1 + rng.below(Window.DAYS - first);
        int weekdays = 1 + rng.below(127);
        var dayparts = new ArrayList<Interval>();
        for (int left = 1 + rng.below(2); left > 0; left--) {
            int from = 15 * rng.below(96);
            dayparts.add(new Interval(from, from + 15 * (4 + rng.below(48))));
        }
        int step = 3 + rng.below(8);
        return new Campaign(firstDay, endDay, weekdays, dayparts, step, rng.below(step));
    }

    boolean runsOn(int screen) {
        return screen % step == offset;
    }

    /** When the campaign may run, in UTC. */
    Map<Zone, List<Interval>> planDayparts(Window window) {
        var locals = new ArrayList<Interval>();
        for (int day = firstDay; day < endDay; day++) {
            if ((weekdays >> (day - window.start()) % 7 & 1) == 0) continue;
            for (var daypart : dayparts) locals.add(daypart.onDay(day));
        }
        var planned = new EnumMap<Zone, List<Interval>>(Zone.class);
        for (var zone : Zone.values()) planned.put(zone, zone.toUtc(locals, window.summer()));
        return planned;
    }
}
