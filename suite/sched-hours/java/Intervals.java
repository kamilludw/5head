import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Lists that are sorted by start, where no two overlap or touch. */
final class Intervals {
    private Intervals() {}

    /** Sorts the intervals in place and joins those that overlap or touch. */
    static List<Interval> normalise(List<Interval> intervals) {
        Collections.sort(intervals);
        var joined = new ArrayList<Interval>();
        for (var interval : intervals) {
            var last = joined.isEmpty() ? null : joined.getLast();
            if (last == null || interval.from() > last.to()) joined.add(interval);
            else joined.set(joined.size() - 1, new Interval(last.from(), Math.max(last.to(), interval.to())));
        }
        return joined;
    }

    static List<Interval> subtract(List<Interval> intervals, List<Interval> holes) {
        var rest = new ArrayList<Interval>();
        int first = 0;
        for (var interval : intervals) {
            int start = interval.from();
            while (first < holes.size() && holes.get(first).to() <= start) first++;
            for (int h = first; h < holes.size() && holes.get(h).from() < interval.to(); h++) {
                var hole = holes.get(h);
                if (start < hole.from()) rest.add(new Interval(start, hole.from()));
                start = hole.to();
            }
            if (start < interval.to()) rest.add(new Interval(start, interval.to()));
        }
        return rest;
    }

    static List<Interval> intersect(List<Interval> xs, List<Interval> ys) {
        var common = new ArrayList<Interval>();
        int x = 0;
        int y = 0;
        while (x < xs.size() && y < ys.size()) {
            var a = xs.get(x);
            var b = ys.get(y);
            int from = Math.max(a.from(), b.from());
            int to = Math.min(a.to(), b.to());
            if (from < to) common.add(new Interval(from, to));
            if (a.to() < b.to()) x++;
            else y++;
        }
        return common;
    }
}
