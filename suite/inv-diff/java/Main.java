import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.function.Function;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int NIGHTS = 8;
static final int FIRST_NIGHT = 20_000;
static final int JOINING = 400;

enum Field { NAME, COUNTRY, CITY, LAT, LON, VENUE, WIDTH, HEIGHT, FLOOR_CENTS, WEEKLY_IMPRESSIONS, OPEN_HOUR, CLOSE_HOUR, BLOCKED_CATEGORIES, TAGS }

sealed interface Value {}

record Text(String text) implements Value {}

record Whole(int number) implements Value {}

record Real(double number) implements Value {}

record Tags(List<String> tags) implements Value {}

record Change(Field field, Value from, Value to) {}

record ScreenChange(String code, List<Change> changes) {}

record Patch(List<String> removed, List<Screen> added, List<ScreenChange> changed) {
    boolean isEmpty() {
        return removed.isEmpty() && added.isEmpty() && changed.isEmpty();
    }
}

/** What differs between two versions of a screen. */
static final class Comparison {
    private final List<Change> changes = new ArrayList<>();

    static List<Change> of(Screen before, Screen after) {
        var comparison = new Comparison();
        comparison.compare(Field.NAME, before.name(), after.name());
        comparison.compare(Field.COUNTRY, before.country(), after.country());
        comparison.compare(Field.CITY, before.city(), after.city());
        comparison.compare(Field.LAT, before.lat(), after.lat());
        comparison.compare(Field.LON, before.lon(), after.lon());
        comparison.compare(Field.VENUE, before.venue(), after.venue());
        comparison.compare(Field.WIDTH, before.width(), after.width());
        comparison.compare(Field.HEIGHT, before.height(), after.height());
        comparison.compare(Field.FLOOR_CENTS, before.floorCents(), after.floorCents());
        comparison.compare(Field.WEEKLY_IMPRESSIONS, before.weeklyImpressions(), after.weeklyImpressions());
        comparison.compare(Field.OPEN_HOUR, before.openHour(), after.openHour());
        comparison.compare(Field.CLOSE_HOUR, before.closeHour(), after.closeHour());
        comparison.compare(Field.BLOCKED_CATEGORIES, before.blockedCategories(), after.blockedCategories());
        comparison.compare(Field.TAGS, before.tags(), after.tags());
        return comparison.changes;
    }

    private void compare(Field field, String from, String to) {
        if (!from.equals(to)) changes.add(new Change(field, new Text(from), new Text(to)));
    }

    private void compare(Field field, int from, int to) {
        if (from != to) changes.add(new Change(field, new Whole(from), new Whole(to)));
    }

    private void compare(Field field, double from, double to) {
        if (from != to) changes.add(new Change(field, new Real(from), new Real(to)));
    }

    private void compare(Field field, List<String> from, List<String> to) {
        if (!from.equals(to)) changes.add(new Change(field, new Tags(from), new Tags(to)));
    }
}

/** A copy of a screen that can be edited. */
static final class Draft {
    final int id;
    final String code;
    String name;
    String country;
    String city;
    double lat;
    double lon;
    String venue;
    int width;
    int height;
    int floorCents;
    int weeklyImpressions;
    int openHour;
    int closeHour;
    int blockedCategories;
    List<String> tags;

    Draft(Screen s) {
        id = s.id();
        code = s.code();
        name = s.name();
        country = s.country();
        city = s.city();
        lat = s.lat();
        lon = s.lon();
        venue = s.venue();
        width = s.width();
        height = s.height();
        floorCents = s.floorCents();
        weeklyImpressions = s.weeklyImpressions();
        openHour = s.openHour();
        closeHour = s.closeHour();
        blockedCategories = s.blockedCategories();
        tags = s.tags();
    }

    Screen toScreen() {
        return new Screen(
                id, code, name, country, city, lat, lon, venue, width, height,
                floorCents, weeklyImpressions, openHour, closeHour, blockedCategories, tags);
    }

    void apply(Change change) {
        var to = change.to();
        switch (change.field()) {
            case NAME -> name = ((Text) to).text();
            case COUNTRY -> country = ((Text) to).text();
            case CITY -> city = ((Text) to).text();
            case LAT -> lat = ((Real) to).number();
            case LON -> lon = ((Real) to).number();
            case VENUE -> venue = ((Text) to).text();
            case WIDTH -> width = ((Whole) to).number();
            case HEIGHT -> height = ((Whole) to).number();
            case FLOOR_CENTS -> floorCents = ((Whole) to).number();
            case WEEKLY_IMPRESSIONS -> weeklyImpressions = ((Whole) to).number();
            case OPEN_HOUR -> openHour = ((Whole) to).number();
            case CLOSE_HOUR -> closeHour = ((Whole) to).number();
            case BLOCKED_CATEGORIES -> blockedCategories = ((Whole) to).number();
            case TAGS -> tags = ((Tags) to).tags();
        }
    }
}

static Map<String, Screen> indexByCode(List<Screen> screens) {
    return screens.stream().collect(Collectors.toMap(Screen::code, Function.identity()));
}

static Patch diff(List<Screen> older, List<Screen> newer) {
    var before = indexByCode(older);
    var after = indexByCode(newer);
    var removed = older.stream().map(Screen::code).filter(code -> !after.containsKey(code)).toList();
    var added = new ArrayList<Screen>();
    var changed = new ArrayList<ScreenChange>();
    for (var screen : newer) {
        var old = before.get(screen.code());
        if (old == null) {
            added.add(screen);
            continue;
        }
        var changes = Comparison.of(old, screen);
        if (!changes.isEmpty()) changed.add(new ScreenChange(screen.code(), changes));
    }
    return new Patch(removed, added, changed);
}

static List<Screen> apply(List<Screen> older, Patch patch) {
    var removed = new HashSet<>(patch.removed());
    var changed = new HashMap<String, List<Change>>();
    for (var change : patch.changed()) changed.put(change.code(), change.changes());
    var result = new ArrayList<Screen>();
    for (var screen : older) {
        if (removed.contains(screen.code())) continue;
        var changes = changed.get(screen.code());
        if (changes == null) {
            result.add(screen);
            continue;
        }
        var draft = new Draft(screen);
        changes.forEach(draft::apply);
        result.add(draft.toScreen());
    }
    result.addAll(patch.added());
    return result;
}

static void prove(List<Screen> older, List<Screen> newer, Patch patch) {
    var result = apply(older, patch);
    if (!diff(result, newer).isEmpty() || result.size() != newer.size()) {
        throw new IllegalStateException("the patch does not lead to the new snapshot");
    }
}

// --- Snapshots

static void edit(Draft s, Rng rng) {
    switch (rng.below(9)) {
        case 0 -> s.floorCents = 50 + rng.below(1950);
        case 1 -> s.weeklyImpressions = 500 + rng.below(400_000);
        case 2 -> s.name += " " + "ABCD".charAt(rng.below(4));
        case 3 -> {
            s.lat += (rng.nextFloat() - 0.5) * 0.001;
            s.lon += (rng.nextFloat() - 0.5) * 0.001;
        }
        case 4 -> s.venue = Pool.VENUES.get(rng.below(16));
        case 5 -> {
            int width = s.width;
            s.width = s.height;
            s.height = width;
        }
        case 6 -> {
            s.openHour = rng.below(10);
            s.closeHour = 20 + rng.below(5);
        }
        case 7 -> {
            var tags = new ArrayList<>(s.tags);
            if (tags.size() > 2) tags.removeFirst();
            else tags.add(Pool.TAGS.get(rng.below(32)));
            s.tags = tags;
        }
        default -> s.blockedCategories ^= 1 << rng.below(24);
    }
}

static Screen maybeEdit(Screen screen, Rng rng) {
    if (rng.below(20) != 0) return screen;
    var draft = new Draft(screen);
    int edits = 1 + rng.below(3);
    for (int n = 0; n < edits; n++) edit(draft, rng);
    return draft.toScreen();
}

static List<Screen> makeSnapshot(int night) {
    var pool = Pool.make(FIRST_NIGHT + JOINING * (NIGHTS - 1), 4);
    var screens = new ArrayList<>(pool.subList(0, FIRST_NIGHT));
    for (int n = 1; n <= night; n++) {
        var rng = new Rng(100 + n);
        screens.removeIf(_ -> rng.below(50) == 0);
        screens.replaceAll(screen -> maybeEdit(screen, rng));
        int known = FIRST_NIGHT + JOINING * (n - 1);
        screens.addAll(pool.subList(known, known + JOINING));
    }
    var rng = new Rng(200 + night);
    for (int i = screens.size() - 1; i > 0; i--) Collections.swap(screens, i, rng.below(i + 1));
    return screens;
}

// --- Hashing

static void hashValue(Hash hash, Value value) {
    switch (value) {
        case Text(String text) -> hash.addString(text);
        case Whole(int number) -> hash.addFloat(number);
        case Real(double number) -> hash.addFloat(number);
        case Tags(List<String> tags) -> {
            hash.add(tags.size());
            tags.forEach(hash::addString);
        }
    }
}

static int hashPatch(Patch patch) {
    var hash = new Hash();
    hash.add(patch.removed().size());
    patch.removed().forEach(hash::addString);
    hash.add(patch.added().size());
    for (var screen : patch.added()) hash.addString(screen.code());
    hash.add(patch.changed().size());
    for (var screen : patch.changed()) {
        hash.addString(screen.code());
        for (var change : screen.changes()) {
            hash.add(change.field().ordinal());
            hashValue(hash, change.from());
            hashValue(hash, change.to());
        }
    }
    return hash.value();
}

void main(String[] args) {
    var snapshots = IntStream.range(0, NIGHTS).mapToObj(night -> makeSnapshot(night)).toList();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int night = rng.below(NIGHTS);
        var older = snapshots.get(night);
        var newer = snapshots.get((night + 1 + rng.below(NIGHTS - 1)) % NIGHTS);
        var patch = diff(older, newer);
        prove(older, newer, patch);
        return hashPatch(patch);
    });
}
