import java.util.OptionalInt;

/**
 * The values of each field, ascending.
 *
 * @param weekdays 0 is Sunday
 * @param eitherDay whether a matching day of the month or a matching weekday is enough
 */
record Schedule(int[] minutes, int[] hours, int[] days, int[] months, int[] weekdays, boolean eitherDay) {
    private static final int SEARCH_YEARS = 10;
    private static final int MINUTES_PER_DAY = 1440;

    static Schedule parse(String expression) throws CronException {
        String[] texts = expression.split(" ", -1);
        if (texts.length != Field.values().length) throw new CronException(CronException.Kind.FIELD_COUNT, 0);
        return new Schedule(
                Field.MINUTE.parse(texts[0]), Field.HOUR.parse(texts[1]), Field.DAY.parse(texts[2]), Field.MONTH.parse(texts[3]),
                foldSunday(Field.WEEKDAY.parse(texts[4])), !texts[2].startsWith("*") && !texts[4].startsWith("*"));
    }

    /** Sunday is both 0 and 7 in an expression, and 0 from here on. */
    private static int[] foldSunday(int[] weekdays) {
        int last = weekdays.length - 1;
        if (weekdays[last] != 7) return weekdays;
        int from = weekdays[0] == 0 ? 1 : 0;
        var folded = new int[1 + last - from];
        System.arraycopy(weekdays, from, folded, 1, last - from);
        return folded;
    }

    OptionalInt nextFire(int after) {
        int start = after + 1;
        int today = start / MINUTES_PER_DAY;
        var time = nextTime(start % MINUTES_PER_DAY);
        var day = nextDay(time.isPresent() ? today : today + 1);
        if (day.isEmpty()) return day;
        int minuteOfDay = day.getAsInt() == today ? time.getAsInt() : hours[0] * 60 + minutes[0];
        return OptionalInt.of(day.getAsInt() * MINUTES_PER_DAY + minuteOfDay);
    }

    /** The first matching minute of the day that is not before {@code from}. */
    private OptionalInt nextTime(int from) {
        int hour = from / 60;
        if (contains(hours, hour)) {
            for (int minute : minutes) {
                if (minute >= from % 60) return OptionalInt.of(hour * 60 + minute);
            }
        }
        for (int later : hours) {
            if (later > hour) return OptionalInt.of(later * 60 + minutes[0]);
        }
        return OptionalInt.empty();
    }

    /** The first matching day that is not before {@code from}. */
    private OptionalInt nextDay(int from) {
        var date = Date.of(from);
        int day = date.day();
        int month = date.month();
        for (int year = date.year(); year <= date.year() + SEARCH_YEARS; year++) {
            for (; month <= 12; month++) {
                if (contains(months, month)) {
                    int beforeMonth = new Date(year, month, 1).dayNumber() - 1;
                    int length = Date.daysInMonth(year, month);
                    for (; day <= length; day++) {
                        if (matchesDay(day, beforeMonth + day)) return OptionalInt.of(beforeMonth + day);
                    }
                }
                day = 1;
            }
            month = 1;
        }
        return OptionalInt.empty();
    }

    private boolean matchesDay(int day, int dayNumber) {
        boolean inDays = contains(days, day);
        // 1970-01-01 was a Thursday.
        boolean inWeekdays = contains(weekdays, (dayNumber + 4) % 7);
        return inDays && inWeekdays || eitherDay && (inDays || inWeekdays);
    }

    private static boolean contains(int[] values, int wanted) {
        for (int value : values) {
            if (value == wanted) return true;
        }
        return false;
    }
}
