import java.util.ArrayList;
import java.util.List;

enum Zone {
    AZORES(-60, true),
    LONDON(0, true),
    PARIS(60, true),
    HELSINKI(120, true),
    REYKJAVIK(0, false),
    MOSCOW(180, false);

    /** Minutes ahead of UTC, without summer time. */
    private final int offset;
    private final boolean hasSummerTime;

    Zone(int offset, boolean hasSummerTime) {
        this.offset = offset;
        this.hasSummerTime = hasSummerTime;
    }

    private int toUtc(int local, Interval summer) {
        int standard = local - offset;
        if (!hasSummerTime) return standard;
        int ahead = standard - 60;
        if (summer.contains(ahead)) return ahead;
        // Neither reading is right for a minute that the clocks skip.
        return summer.contains(standard) ? summer.from() : standard;
    }

    List<Interval> toUtc(List<Interval> locals, Interval summer) {
        var intervals = new ArrayList<Interval>();
        for (var local : locals) {
            var interval = new Interval(toUtc(local.from(), summer), toUtc(local.to(), summer));
            if (interval.from() < interval.to()) intervals.add(interval);
        }
        return Intervals.normalise(intervals);
    }
}
