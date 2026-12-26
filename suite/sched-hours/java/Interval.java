import java.util.Comparator;

/**
 * Minutes. Whether they are local or UTC depends on where it is used.
 *
 * @param to exclusive
 */
record Interval(int from, int to) implements Comparable<Interval> {
    private static final Comparator<Interval> BY_START = Comparator.comparingInt(Interval::from).thenComparingInt(Interval::to);

    @Override
    public int compareTo(Interval other) {
        return BY_START.compare(this, other);
    }

    boolean contains(int minute) {
        return minute >= from && minute < to;
    }

    /** Moves minutes of the day to a day. */
    Interval onDay(int day) {
        return new Interval(day * Calendar.MINUTES_PER_DAY + from, day * Calendar.MINUTES_PER_DAY + to);
    }
}
