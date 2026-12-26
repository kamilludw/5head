import java.util.ArrayList;
import java.util.List;
import lib.Rng;

/**
 * The three weeks around a change of the clocks.
 *
 * @param start the first day, a Monday
 * @param summer when summer time is in force that year, in UTC
 */
record Window(int start, Interval summer) {
    static final int DAYS = 21;
    private static final int DAYS_BEFORE_CHANGE = 13;

    static Window draw(Rng rng) {
        int year = 2026 + rng.below(20);
        int change = Calendar.lastSunday(year, rng.below(2) == 0 ? Calendar.MARCH : Calendar.OCTOBER);
        return new Window(change - DAYS_BEFORE_CHANGE, Calendar.summerTime(year));
    }

    /** Local times at which a screen is closed although its opening hours say otherwise. */
    List<Interval> drawExceptions(Rng rng) {
        var exceptions = new ArrayList<Interval>();
        for (int left = rng.below(4); left > 0; left--) {
            int day = start + rng.below(DAYS);
            if (rng.below(3) == 0) {
                exceptions.add(new Interval(0, Calendar.MINUTES_PER_DAY * (1 + rng.below(3))).onDay(day));
                continue;
            }
            int from = 15 * rng.below(96);
            exceptions.add(new Interval(from, from + 15 * (1 + rng.below(32))).onDay(day));
        }
        return exceptions;
    }
}
