/** Days are counted from 1970-01-01, minutes from its start. */
final class Calendar {
    static final int MINUTES_PER_DAY = 1440;
    static final int MARCH = 3;
    static final int OCTOBER = 10;

    private Calendar() {}

    /** The day number of a date. Years start in March here, which puts the leap day last. */
    private static int dayNumber(int year, int month, int day) {
        int marchYear = month > 2 ? year : year - 1;
        int monthsSinceMarch = (month + 9) % 12;
        int leapDays = marchYear / 4 - marchYear / 100 + marchYear / 400;
        return 365 * marchYear + leapDays + (153 * monthsSinceMarch + 2) / 5 + day - 1 - 719_468;
    }

    /** The last Sunday of a month with 31 days. */
    static int lastSunday(int year, int month) {
        int last = dayNumber(year, month, 31);
        // 1970-01-01 was a Thursday.
        return last - (last + 4) % 7;
    }

    /** When summer time is in force in a year, in UTC. */
    static Interval summerTime(int year) {
        return new Interval(lastSunday(year, MARCH) * MINUTES_PER_DAY + 60, lastSunday(year, OCTOBER) * MINUTES_PER_DAY + 60);
    }
}
