import java.util.List;
import java.util.OptionalInt;
import java.util.stream.IntStream;

/** The fields of an expression, in order. */
enum Field {
    MINUTE(0, 59),
    HOUR(0, 23),
    DAY(1, 31),
    MONTH(1, 12, "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"),
    WEEKDAY(0, 7, "SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT");

    final int min;
    final int max;
    private final List<String> names;

    Field(int min, int max, String... names) {
        this.min = min;
        this.max = max;
        this.names = List.of(names);
    }

    String write(int value, boolean named) {
        return named && value - min < names.size() ? names.get(value - min) : String.valueOf(value);
    }

    /** The values of the field that the text allows, ascending. */
    int[] parse(String text) throws CronException {
        var allowed = new boolean[max + 1];
        for (var item : text.split(",", -1)) {
            var range = parseItem(item);
            for (int value = range.from(); value <= range.to(); value += range.step()) allowed[value] = true;
        }
        return IntStream.rangeClosed(min, max).filter(value -> allowed[value]).toArray();
    }

    private record Range(int from, int to, int step) {}

    private Range parseItem(String text) throws CronException {
        int slash = text.indexOf('/');
        String range = slash < 0 ? text : text.substring(0, slash);
        int from = min;
        int to = max;
        if (!range.equals("*")) {
            int dash = range.indexOf('-');
            from = parseValue(dash < 0 ? range : range.substring(0, dash));
            if (dash >= 0) to = parseValue(range.substring(dash + 1));
            else if (slash < 0) to = from;
            if (from > to) throw new CronException(CronException.Kind.REVERSED_RANGE, ordinal());
        }
        if (slash < 0) return new Range(from, to, 1);
        int step = parseNumber(text.substring(slash + 1)).orElse(0);
        if (step == 0) throw new CronException(CronException.Kind.BAD_STEP, ordinal());
        return new Range(from, to, step);
    }

    private int parseValue(String text) throws CronException {
        var number = parseNumber(text);
        int value = number.isPresent() ? number.getAsInt() : valueOfName(text);
        if (value < min || value > max) throw new CronException(CronException.Kind.OUT_OF_RANGE, ordinal());
        return value;
    }

    private int valueOfName(String text) throws CronException {
        for (int n = 0; n < names.size(); n++) {
            if (names.get(n).equalsIgnoreCase(text)) return min + n;
        }
        throw new CronException(CronException.Kind.BAD_VALUE, ordinal());
    }

    /** A number has digits only, and few enough for an {@code int}. */
    private static OptionalInt parseNumber(String text) {
        boolean isNumber = !text.isEmpty() && text.length() < 10 && text.chars().allMatch(c -> c >= '0' && c <= '9');
        return isNumber ? OptionalInt.of(Integer.parseInt(text)) : OptionalInt.empty();
    }
}
