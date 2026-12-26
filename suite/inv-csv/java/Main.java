import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.function.Function;
import java.util.regex.Pattern;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

enum Column { CODE, NAME, COUNTRY, CITY, LAT, LON, VENUE, SIZE, FLOOR, IMPRESSIONS, HOURS, TAGS }

static final int COLUMN_COUNT = Column.values().length;

record Frame(
        String code, String name, String country, String city, double lat, double lon, String venue, int width, int height,
        int floorCents, int weeklyImpressions, int openHour, int closeHour, List<String> tags) {}

sealed interface RowError {}

record WrongCellCount(int line, int found) implements RowError {}

record Malformed(int line) implements RowError {}

record Missing(int line, Column column) implements RowError {}

record Invalid(int line, Column column, String text) implements RowError {}

record Duplicate(int line, String code, int firstLine) implements RowError {}

record Ingested(List<Frame> frames, List<RowError> errors) {}

// --- Parsing

record Row(int line, List<String> cells, boolean malformed) {}

static final class Reader {
    private enum State { START, BARE, QUOTED, CLOSED }

    private final String text;
    private int position;
    private int line = 1;

    Reader(String text, int start) {
        this.text = text;
        position = start;
    }

    /** The next row that is not blank, or null at the end. */
    Row next() {
        while (position < text.length()) {
            var row = readRow();
            if (row.cells().size() > 1 || !row.cells().getFirst().isBlank()) return row;
        }
        return null;
    }

    private Row readRow() {
        int firstLine = line;
        var cells = new ArrayList<String>(COLUMN_COUNT);
        boolean malformed = false;
        var state = State.START;
        String unescaped = "";
        int from = position;
        int closedAt = 0;
        for (int pos = position; pos < text.length(); pos++) {
            char c = text.charAt(pos);
            if (c == '\n') line++;

            if (state == State.QUOTED) {
                if (c == '"') {
                    state = State.CLOSED;
                    closedAt = pos;
                }
            } else if (c == ',' || c == '\n') {
                cells.add(unescaped + text.substring(from, state == State.CLOSED ? closedAt : pos));
                if (c == '\n') {
                    position = pos + 1;
                    return new Row(firstLine, cells, malformed);
                }
                state = State.START;
                unescaped = "";
                from = pos + 1;
            } else if (state == State.START && c == '"') {
                state = State.QUOTED;
                from = pos + 1;
            } else if (state == State.START && !isSpace(c)) {
                state = State.BARE;
            } else if (state == State.CLOSED && c == '"' && closedAt == pos - 1) {
                unescaped += text.substring(from, pos);
                state = State.QUOTED;
                from = pos + 1;
            } else if (state == State.CLOSED && !isSpace(c)) {
                malformed = true;
            }
        }
        cells.add(unescaped + text.substring(from, state == State.CLOSED ? closedAt : text.length()));
        position = text.length();
        return new Row(firstLine, cells, malformed || state == State.QUOTED);
    }

    private static boolean isSpace(char c) {
        return c == ' ' || c == '\t' || c == '\r';
    }
}

// --- Validation

record Size(int width, int height) {}

record Hours(int open, int close) {}

/** Every method gets a trimmed cell and returns null if it is invalid. An empty one always is, except for the tags. */
static final class Cells {
    private static final Set<String> COUNTRIES = new HashSet<>(Pool.COUNTRIES);
    private static final Set<String> VENUES = new HashSet<>(Pool.VENUES);
    private static final Set<String> TAGS = new HashSet<>(Pool.TAGS);

    private static final Pattern CODE = Pattern.compile("SCR-[0-9]{6}");
    private static final Pattern WHITESPACE = Pattern.compile("\\s+");

    static String parseCode(String cell) {
        String code = cell.toUpperCase(Locale.ROOT);
        return CODE.matcher(code).matches() ? code : null;
    }

    static String parseText(String cell) {
        return cell.isEmpty() ? null : WHITESPACE.matcher(cell).replaceAll(" ");
    }

    static String parseCountry(String cell) {
        String country = cell.toUpperCase(Locale.ROOT);
        if (country.equals("UK")) return "GB";
        return COUNTRIES.contains(country) ? country : null;
    }

    static String parseVenue(String cell) {
        String venue = cell.toLowerCase(Locale.ROOT).replace(' ', '_').replace('-', '_');
        return VENUES.contains(venue) ? venue : null;
    }

    private static Double parseDecimal(String cell) {
        String text = cell.replace(',', '.');
        int digits = 0;
        int points = 0;
        for (int i = text.startsWith("-") ? 1 : 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (isDigit(c)) digits++;
            else if (c == '.') points++;
            else return null;
        }
        return digits > 0 && points <= 1 ? Double.valueOf(text) : null;
    }

    static Double parseDegrees(String cell, double limit) {
        Double degrees = parseDecimal(cell);
        return degrees != null && Math.abs(degrees) <= limit ? degrees : null;
    }

    static Integer parseCents(String cell) {
        Double amount = parseDecimal(cell);
        return amount != null && amount > 0 ? (int) Math.floor(amount * 100 + 0.5) : null;
    }

    static Integer parseCount(String cell) {
        int count = 0;
        int digits = 0;
        for (int i = 0; i < cell.length(); i++) {
            char c = cell.charAt(i);
            if (isDigit(c)) {
                if (++digits > 9) return null;
                count = count * 10 + (c - '0');
            } else if (c != ' ' && c != ',' && c != '\'') {
                return null;
            }
        }
        return digits > 0 ? count : null;
    }

    static Size parseSize(String cell) {
        String lower = cell.toLowerCase(Locale.ROOT);
        int x = lower.indexOf('x');
        if (x < 0) return null;
        Integer width = parseCount(lower.substring(0, x));
        Integer height = parseCount(lower.substring(x + 1));
        return width != null && height != null ? new Size(width, height) : null;
    }

    private static Integer parseHour(String text) {
        return parseCount(text.endsWith(":00") ? text.substring(0, text.length() - 3) : text);
    }

    static Hours parseHours(String cell) {
        if (cell.equals("24h")) return new Hours(0, 24);
        int dash = cell.indexOf('-');
        if (dash < 0) return null;
        Integer open = parseHour(cell.substring(0, dash));
        Integer close = parseHour(cell.substring(dash + 1));
        return open != null && close != null && open < close && close <= 24 ? new Hours(open, close) : null;
    }

    static List<String> parseTags(String cell) {
        var tags = new ArrayList<String>();
        for (String part : cell.split("\\|")) {
            String tag = part.strip().toLowerCase(Locale.ROOT);
            if (tag.isEmpty() || tags.contains(tag)) continue;
            if (!TAGS.contains(tag)) return null;
            tags.add(tag);
        }
        tags.sort(Comparator.naturalOrder());
        return tags;
    }

    private static boolean isDigit(char c) {
        return c >= '0' && c <= '9';
    }
}

static <T> T read(Row row, Column column, List<RowError> errors, Function<String, T> parse) {
    String text = row.cells().get(column.ordinal()).strip();
    T value = parse.apply(text);
    if (value == null) errors.add(text.isEmpty() ? new Missing(row.line(), column) : new Invalid(row.line(), column, text));
    return value;
}

/** Null if the row is faulty; then {@code errors} has the reasons. */
static Frame normalise(Row row, List<RowError> errors) {
    if (row.malformed()) {
        errors.add(new Malformed(row.line()));
        return null;
    }
    if (row.cells().size() != COLUMN_COUNT) {
        errors.add(new WrongCellCount(row.line(), row.cells().size()));
        return null;
    }
    int before = errors.size();
    String code = read(row, Column.CODE, errors, Cells::parseCode);
    String name = read(row, Column.NAME, errors, Cells::parseText);
    String country = read(row, Column.COUNTRY, errors, Cells::parseCountry);
    String city = read(row, Column.CITY, errors, Cells::parseText);
    Double lat = read(row, Column.LAT, errors, cell -> Cells.parseDegrees(cell, 90));
    Double lon = read(row, Column.LON, errors, cell -> Cells.parseDegrees(cell, 180));
    String venue = read(row, Column.VENUE, errors, Cells::parseVenue);
    Size size = read(row, Column.SIZE, errors, Cells::parseSize);
    Integer floorCents = read(row, Column.FLOOR, errors, Cells::parseCents);
    Integer weeklyImpressions = read(row, Column.IMPRESSIONS, errors, Cells::parseCount);
    Hours hours = read(row, Column.HOURS, errors, Cells::parseHours);
    List<String> tags = read(row, Column.TAGS, errors, Cells::parseTags);
    if (errors.size() > before) return null;
    return new Frame(
            code, name, country, city, lat, lon, venue, size.width(), size.height(), floorCents, weeklyImpressions, hours.open(), hours.close(), tags);
}

/** Lines count from {@code start}. */
static Ingested ingest(String text, int start) {
    var frames = new ArrayList<Frame>();
    var errors = new ArrayList<RowError>();
    var lineOf = new HashMap<String, Integer>();
    var reader = new Reader(text, start);
    for (var row = reader.next(); row != null; row = reader.next()) {
        var frame = normalise(row, errors);
        if (frame == null) continue;
        Integer firstLine = lineOf.putIfAbsent(frame.code(), row.line());
        if (firstLine == null) frames.add(frame);
        else errors.add(new Duplicate(row.line(), frame.code(), firstLine));
    }
    return new Ingested(frames, errors);
}

// --- The feed

/** By column. */
static final List<String> INVALID = List.of("SCR-12A4", " ", "XX", " ", "91.5", "n/a", "billboard", "1080*1920", "-1.50", "12k", "22:00-06:00", "food|disco");

/** {@code units} as a decimal number with that many places. */
static String decimal(int units, int places, String point) {
    String sign = units < 0 ? "-" : "";
    String digits = ("%0" + (places + 1) + "d").formatted(Math.abs(units));
    int split = digits.length() - places;
    return sign + digits.substring(0, split) + point + digits.substring(split);
}

static String thousands(int n, String separator) {
    return n < 1000 ? Integer.toString(n) : "%d%s%03d".formatted(n / 1000, separator, n % 1000);
}

static String messyName(Screen s, int style) {
    return switch (style) {
        case 0, 1 -> "%s, \"The %s\" side".formatted(s.name(), s.city());
        case 2 -> s.name() + "   rear";
        case 3 -> s.name() + "\nLevel 2";
        default -> s.name();
    };
}

static String messyVenue(String venue, int style) {
    return switch (style) {
        case 0 -> venue.toUpperCase(Locale.ROOT);
        case 1 -> venue.replace('_', ' ');
        case 2 -> venue.replace('_', '-');
        default -> venue;
    };
}

static String messyHours(int open, int close, boolean isShort) {
    if (!isShort) return "%02d:00-%d:00".formatted(open, close);
    return open == 0 ? "24h" : open + "-" + close;
}

static String pick(Rng rng, String... from) {
    return from[rng.below(from.length)];
}

static List<String> writeValues(Screen s, Rng rng) {
    boolean isLower = rng.below(10) == 0;
    String point = pick(rng, ",", ".", ".");
    String country = s.country().equals("GB") ? "UK" : s.country();
    return List.of(
            isLower ? s.code().toLowerCase(Locale.ROOT) : s.code(),
            messyName(s, rng.below(20)),
            isLower ? country.toLowerCase(Locale.ROOT) : country,
            s.city(),
            decimal((int) Math.floor(s.lat() * 1e6 + 0.5), 6, point),
            decimal((int) Math.floor(s.lon() * 1e6 + 0.5), 6, point),
            messyVenue(s.venue(), rng.below(4)),
            s.width() + pick(rng, "x", " X ") + s.height(),
            decimal(s.floorCents(), 2, point),
            thousands(s.weeklyImpressions(), pick(rng, "", ",", " ", "'")),
            messyHours(s.openHour(), s.closeHour(), rng.below(2) == 0),
            String.join(pick(rng, "|", " | "), s.tags()));
}

static String writeCell(String value, String invalid, Rng rng) {
    int fault = rng.below(300);
    if (fault == 0) return "";
    String cell = fault == 1 ? invalid : value;
    int style = rng.below(20);
    if (style < 2 || cell.contains(",") || cell.contains("\"") || cell.contains("\n")) {
        cell = '"' + cell.replace("\"", "\"\"") + '"';
    }
    return style == 1 || style == 2 ? "  " + cell + " " : cell;
}

static String writeRow(Screen s, Rng rng) {
    var values = writeValues(s, rng);
    var cells = new ArrayList<String>();
    for (int column = 0; column < COLUMN_COUNT; column++) cells.add(writeCell(values.get(column), INVALID.get(column), rng));
    switch (rng.below(400)) {
        case 0 -> cells.removeLast();
        case 1 -> cells.add("x");
        case 2 -> cells.set(Column.NAME.ordinal(), "\"Old\" Town Hall");
        default -> {}
    }
    return String.join(",", cells) + pick(rng, "\n", "\r\n", "\r\n");
}

/** @param starts where each frame's first row starts */
record Feed(String text, int[] starts) {
    static Feed make() {
        var rng = new Rng(77);
        var pool = Pool.make(20_000, 2);
        var text = new StringBuilder();
        var starts = new int[pool.size()];
        for (int i = 0; i < starts.length; i++) {
            starts[i] = text.length();
            text.append(writeRow(pool.get(i), rng));
            if (rng.below(25) == 0) text.append(writeRow(pool.get(rng.below(i + 1)), rng));
            if (rng.below(50) == 0) text.append(pick(rng, "\n", "  \r\n"));
        }
        text.append("SCR-999999,\"Harbour Street 1");
        return new Feed(text.toString(), starts);
    }
}

// --- Hashing

static void hashError(Hash hash, RowError error) {
    switch (error) {
        case WrongCellCount(int line, int found) -> {
            hash.add(0);
            hash.add(line);
            hash.add(found);
        }
        case Malformed(int line) -> {
            hash.add(1);
            hash.add(line);
        }
        case Missing(int line, Column column) -> {
            hash.add(2);
            hash.add(line);
            hash.add(column.ordinal());
        }
        case Invalid(int line, Column column, String text) -> {
            hash.add(3);
            hash.add(line);
            hash.add(column.ordinal());
            hash.addString(text);
        }
        case Duplicate(int line, String code, int firstLine) -> {
            hash.add(4);
            hash.add(line);
            hash.addString(code);
            hash.add(firstLine);
        }
    }
}

static void hashFrame(Hash hash, Frame f, boolean withText) {
    hash.addFloat(f.lat());
    hash.addFloat(f.lon());
    for (int n : new int[] {f.width(), f.height(), f.floorCents(), f.weeklyImpressions(), f.openHour(), f.closeHour(), f.tags().size()}) hash.add(n);
    if (!withText) return;
    for (var text : List.of(f.code(), f.name(), f.country(), f.city(), f.venue())) hash.addString(text);
    f.tags().forEach(hash::addString);
}

void main(String[] args) {
    var feed = Feed.make();

    Bench.run(args, i -> {
        int skipped = new Rng(i).below(5000);
        var ingested = ingest(feed.text(), feed.starts()[skipped]);
        var hash = new Hash();
        hash.add(ingested.frames().size());
        for (int n = 0; n < ingested.frames().size(); n++) hashFrame(hash, ingested.frames().get(n), n % 8 == 0);
        hash.add(ingested.errors().size());
        for (var error : ingested.errors()) hashError(hash, error);
        return hash.value();
    });
}
