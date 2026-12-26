import java.util.List;
import java.util.Locale;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int LINES = 100_000;
static final int LINES_PER_ROUND = 80_000;
static final int LOGGED = 20;
static final int KINDS = 4;

enum Field { CODE, SIZE, HOURS, FLOOR, POSITION, VENUE }

record Size(long width, long height) {}

/** Minutes after midnight. */
record Hours(long opens, long closes) {}

/** In 1/10,000 degree. */
record Position(long latitude, long longitude) {}

record ScreenRecord(long id, Size size, Hours hours, long floorCents, Position position, int venue) {
    void addTo(Hash hash) {
        for (long n : new long[] {id, size.width, size.height, hours.opens, hours.closes, floorCents, position.latitude, position.longitude, venue}) hash.add((int) n);
    }
}

/** What is wrong with a value; which field it belongs to is known one level up. */
abstract static sealed class ValueException extends Exception {
    private static final long serialVersionUID = 1;
}

static final class MissingException extends ValueException {
    private static final long serialVersionUID = 1;

    @Override
    public String getMessage() {
        return "missing";
    }
}

static final class MalformedException extends ValueException {
    private static final long serialVersionUID = 1;
    final String text;

    MalformedException(String text) {
        this.text = text;
    }

    @Override
    public String getMessage() {
        return "cannot read \"" + text + "\"";
    }
}

static final class OutOfRangeException extends ValueException {
    private static final long serialVersionUID = 1;
    final long value;
    final long min;
    final long max;

    OutOfRangeException(long value, long min, long max) {
        this.value = value;
        this.min = min;
        this.max = max;
    }

    @Override
    public String getMessage() {
        return value + " is not between " + min + " and " + max;
    }
}

static final class UnknownException extends ValueException {
    private static final long serialVersionUID = 1;
    final String text;

    UnknownException(String text) {
        this.text = text;
    }

    @Override
    public String getMessage() {
        return "unknown name \"" + text + "\"";
    }
}

static final class FieldException extends Exception {
    private static final long serialVersionUID = 1;
    final Field field;
    final ValueException cause;

    FieldException(Field field, ValueException cause) {
        super(cause);
        this.field = field;
        this.cause = cause;
    }

    @Override
    public String getMessage() {
        return field.name().toLowerCase(Locale.ROOT) + ": " + cause.getMessage();
    }
}

interface Parser<T> {
    T parse(String text) throws ValueException;
}

record Parts(String before, String after) {
    static Parts cut(String text, char separator) throws MalformedException {
        int at = text.indexOf(separator);
        if (at == -1) throw new MalformedException(text);
        return new Parts(text.substring(0, at), text.substring(at + 1));
    }
}

static final class RecordParser {
    private RecordParser() {}

    static ScreenRecord parseRecord(String line) throws FieldException {
        var fields = line.split(";", -1);
        return new ScreenRecord(
                parseField(Field.CODE, fields, RecordParser::parseCode),
                parseField(Field.SIZE, fields, RecordParser::parseSize),
                parseField(Field.HOURS, fields, RecordParser::parseHours),
                parseField(Field.FLOOR, fields, RecordParser::parseMoney),
                parseField(Field.POSITION, fields, RecordParser::parsePosition),
                parseField(Field.VENUE, fields, RecordParser::parseVenue));
    }

    private static <T> T parseField(Field field, String[] fields, Parser<T> parser) throws FieldException {
        try {
            return parser.parse(required(fields, field.ordinal()));
        } catch (ValueException cause) {
            throw new FieldException(field, cause);
        }
    }

    private static String required(String[] fields, int index) throws MissingException {
        if (index >= fields.length || fields[index].isEmpty()) throw new MissingException();
        return fields[index];
    }

    private static long within(long value, long min, long max) throws OutOfRangeException {
        if (value < min || value > max) throw new OutOfRangeException(value, min, max);
        return value;
    }

    private static long parseDigits(String text) throws MalformedException {
        if (text.isEmpty() || text.length() > 9) throw new MalformedException(text);
        long value = 0;
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c < '0' || c > '9') throw new MalformedException(text);
            value = value * 10 + (c - '0');
        }
        return value;
    }

    /** The value in units of the last decimal: {@code one} is 10 to the power of {@code decimals}. */
    private static long parseDecimal(String text, int decimals, int one) throws MalformedException {
        boolean isNegative = text.startsWith("-");
        var parts = Parts.cut(isNegative ? text.substring(1) : text, '.');
        if (parts.after.length() != decimals) throw new MalformedException(text);
        long value = parseDigits(parts.before) * one + parseDigits(parts.after);
        return isNegative ? -value : value;
    }

    private static long parseCode(String text) throws ValueException {
        if (!text.startsWith("SCR-")) throw new MalformedException(text);
        return within(parseDigits(text.substring(4)), 1, 999_999);
    }

    private static long parseDimension(String text) throws ValueException {
        return within(parseDigits(text), 1, 16_384);
    }

    private static Size parseSize(String text) throws ValueException {
        var parts = Parts.cut(text, 'x');
        return new Size(parseDimension(parts.before), parseDimension(parts.after));
    }

    private static long parsePart(String text, int max) throws ValueException {
        return within(parseDigits(text), 0, max);
    }

    private static long parseTime(String text) throws ValueException {
        var parts = Parts.cut(text, ':');
        return parsePart(parts.before, 24) * 60 + parsePart(parts.after, 59);
    }

    private static Hours parseHours(String text) throws ValueException {
        var parts = Parts.cut(text, '-');
        long opens = parseTime(parts.before);
        return new Hours(opens, within(parseTime(parts.after), opens + 1, 1440));
    }

    private static long parseMoney(String text) throws ValueException {
        return within(parseDecimal(text, 2, 100), 1, 100_000);
    }

    private static long parseDegrees(String text, int max) throws ValueException {
        return within(parseDecimal(text, 4, 10_000), -max * 10_000, max * 10_000);
    }

    private static Position parsePosition(String text) throws ValueException {
        var parts = Parts.cut(text, ',');
        return new Position(parseDegrees(parts.before, 90), parseDegrees(parts.after, 180));
    }

    private static int parseVenue(String text) throws UnknownException {
        int venue = Pool.VENUES.indexOf(text);
        if (venue == -1) throw new UnknownException(text);
        return venue;
    }
}

/** Writes the lines, three in ten of them damaged. */
static final class LineWriter {
    private static final List<String> UNKNOWN_VENUES = List.of("kiosk", "library", "museum", "harbour");

    private LineWriter() {}

    static String write(Screen s, Rng rng) {
        var opens = "%02d:%02d".formatted(s.openHour(), 15 * rng.below(4));
        var closes = "%02d:00".formatted(s.closeHour());
        var longitude = formatDegrees(s.lon());
        var fields = new String[] {
            s.code(), s.width() + "x" + s.height(), opens + "-" + closes, "%d.%02d".formatted(s.floorCents() / 100, s.floorCents() % 100),
            formatDegrees(s.lat()) + "," + longitude, s.venue(),
        };
        if (rng.below(10) >= 3) return String.join(";", fields);

        switch (rng.below(11)) {
            case 0 -> {
                return String.join(";", List.of(fields).subList(0, 1 + rng.below(5)));
            }
            case 1 -> fields[rng.below(6)] = "";
            case 2, 3, 4 -> {
                int damaged = rng.below(6);
                var text = new StringBuilder(fields[damaged]);
                text.setCharAt(rng.below(text.length()), '#');
                fields[damaged] = text.toString();
            }
            case 5 -> fields[Field.SIZE.ordinal()] = 20_000 + rng.below(10_000) + "x" + s.height();
            case 6 -> fields[Field.HOURS.ordinal()] = 25 + rng.below(75) + ":00-" + closes;
            case 7 -> fields[Field.HOURS.ordinal()] = opens + "-00:00";
            case 8 -> fields[Field.POSITION.ordinal()] = "%d.%04d,%s".formatted(90 + rng.below(10), 1 + rng.below(9999), longitude);
            case 9 -> fields[Field.VENUE.ordinal()] = UNKNOWN_VENUES.get(rng.below(4));
            default -> fields[Field.FLOOR.ordinal()] = "0.00";
        }
        return String.join(";", fields);
    }

    private static String formatDegrees(double degrees) {
        int scaled = (int) Math.floor(degrees * 10_000 + 0.5);
        return "%s%d.%04d".formatted(scaled < 0 ? "-" : "", Math.abs(scaled) / 10_000, Math.abs(scaled) % 10_000);
    }
}

/** Hashes what the error carries and returns the number of its kind. */
static int hashCause(Hash hash, ValueException cause) {
    return switch (cause) {
        case MissingException _ -> {
            hash.add(0);
            yield 0;
        }
        case MalformedException malformed -> {
            hash.add(1);
            hash.addString(malformed.text);
            yield 1;
        }
        case OutOfRangeException outOfRange -> {
            hash.add(2);
            hash.add((int) outOfRange.value);
            yield 2;
        }
        case UnknownException unknown -> {
            hash.add(3);
            hash.addString(unknown.text);
            yield 3;
        }
    };
}

void main(String[] args) {
    var setup = new Rng(10);
    var lines = Pool.make(LINES, 9).stream().map(screen -> LineWriter.write(screen, setup)).toArray(String[]::new);

    Bench.run(args, i -> {
        int start = new Rng(i).below(LINES);
        var hash = new Hash();
        var counts = new int[KINDS][Field.values().length];
        int logged = 0;
        for (int n = 0; n < LINES_PER_ROUND; n++) {
            try {
                RecordParser.parseRecord(lines[(start + n) % LINES]).addTo(hash);
            } catch (FieldException error) {
                int kind = hashCause(hash, error.cause);
                int field = error.field.ordinal();
                hash.add(field);
                counts[kind][field]++;
                if (logged++ < LOGGED) hash.addString("line " + n + ": " + error.getMessage());
            }
        }
        for (var fields : counts) for (int count : fields) hash.add(count);
        return hash.value();
    });
}
