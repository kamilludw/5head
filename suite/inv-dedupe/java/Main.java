import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int ENTRIES_PER_ITERATION = 20_000;

record Entry(String name, double lat, double lon) {}

/**
 * An entry made ready for comparison.
 *
 * @param trigrams sorted, without repeats
 */
record Listing(int id, String name, int[] trigrams, double lat, double lon, double cosLat) {
    static final double MAX_METRES = 100;
    static final double METRES_PER_DEGREE = 111_195;
    static final double RADIAN = 0.017453292519943295;

    static Listing of(int id, Entry entry) {
        var name = normalise(entry.name());
        return new Listing(id, name, trigramsOf(name), entry.lat(), entry.lon(), Maths.cos(entry.lat() * RADIAN));
    }

    boolean isNear(Listing other) {
        double dy = (lat - other.lat) * METRES_PER_DEGREE;
        double dx = (lon - other.lon) * METRES_PER_DEGREE * cosLat;
        return dx * dx + dy * dy <= MAX_METRES * MAX_METRES;
    }

    /** Shared trigrams over all. */
    double similarityTo(Listing other) {
        var theirs = other.trigrams;
        int shared = 0;
        int i = 0;
        int j = 0;
        while (i < trigrams.length && j < theirs.length) {
            int order = Integer.compare(trigrams[i], theirs[j]);
            if (order == 0) shared++;
            if (order <= 0) i++;
            if (order >= 0) j++;
        }
        return (double) shared / (trigrams.length + theirs.length - shared);
    }
}

// --- Names

/** Of a lower-case character: a letter, a digit or a space. */
static char fold(char c) {
    if (c >= 'a' && c <= 'z' || c >= '0' && c <= '9') return c;
    return switch (c) {
        case 'á', 'à', 'ä', 'å' -> 'a';
        case 'é', 'è', 'ë' -> 'e';
        case 'ó', 'ö', 'ø' -> 'o';
        case 'ú', 'ü' -> 'u';
        default -> ' ';
    };
}

static boolean isNoise(String word) {
    return switch (word) {
        case "", "the", "screen", "digital" -> true;
        default -> false;
    };
}

static String spellOut(String word) {
    return switch (word) {
        case "st", "str" -> "street";
        case "stn" -> "station";
        case "mkt" -> "market";
        case "brg" -> "bridge";
        case "cstl" -> "castle";
        default -> word;
    };
}

static String normalise(String name) {
    var chars = name.toLowerCase(Locale.ROOT).toCharArray();
    for (int n = 0; n < chars.length; n++) chars[n] = fold(chars[n]);
    return Arrays.stream(new String(chars).split(" ")).filter(word -> !isNoise(word)).map(word -> spellOut(word)).collect(Collectors.joining(" "));
}

static int digitOf(char c) {
    if (c == ' ') return 0;
    return c >= 'a' ? c - 'a' + 1 : c - '0' + 27;
}

static int[] trigramsOf(String name) {
    var padded = " " + name + " ";
    var trigrams = new int[name.length()];
    for (int n = 0; n < trigrams.length; n++) {
        trigrams[n] = (digitOf(padded.charAt(n)) * 37 + digitOf(padded.charAt(n + 1))) * 37 + digitOf(padded.charAt(n + 2));
    }
    Arrays.sort(trigrams);
    int count = 0;
    for (int trigram : trigrams) {
        if (count == 0 || trigram != trigrams[count - 1]) trigrams[count++] = trigram;
    }
    return Arrays.copyOf(trigrams, count);
}

// --- Linking

/** Union-find. The root of a cluster is its earliest member. */
static final class Clusters {
    private final int[] parents;

    Clusters(int size) {
        parents = IntStream.range(0, size).toArray();
    }

    int rootOf(int member) {
        int n = member;
        while (parents[n] != n) {
            parents[n] = parents[parents[n]];
            n = parents[n];
        }
        return n;
    }

    void join(int a, int b) {
        int rootA = rootOf(a);
        int rootB = rootOf(b);
        parents[Math.max(rootA, rootB)] = Math.min(rootA, rootB);
    }
}

static final class Linker {
    static final double MIN_LAT = 36;
    static final double MIN_LON = -10;
    static final double CELL_DEGREES = 0.0025;
    static final int COLUMNS = 16_000;

    private final List<Listing> listings;
    private final double threshold;
    private final Clusters clusters;
    private int compared;
    private int matched;
    private double totalSimilarity;

    Linker(List<Listing> listings, double threshold) {
        this.listings = listings;
        this.threshold = threshold;
        clusters = new Clusters(listings.size());
    }

    void linkAll() {
        var cells = new HashMap<Integer, List<Integer>>();
        for (int n = 0; n < listings.size(); n++) {
            var listing = listings.get(n);
            int row = (int) Math.floor((listing.lat() - MIN_LAT) / CELL_DEGREES);
            int column = (int) Math.floor((listing.lon() - MIN_LON) / CELL_DEGREES);
            for (int r = row - 1; r <= row + 1; r++) {
                for (int c = column - 1; c <= column + 1; c++) {
                    for (int earlier : cells.getOrDefault(r * COLUMNS + c, List.of())) compare(n, earlier);
                }
            }
            cells.computeIfAbsent(row * COLUMNS + column, _ -> new ArrayList<>()).add(n);
        }
    }

    private void compare(int n, int earlier) {
        var listing = listings.get(n);
        var other = listings.get(earlier);
        if (!listing.isNear(other)) return;
        compared++;
        double similarity = listing.similarityTo(other);
        if (similarity < threshold) return;
        matched++;
        totalSimilarity += similarity;
        clusters.join(n, earlier);
    }

    void addTo(Hash hash) {
        hash.add(compared);
        hash.add(matched);
        hash.addFloat(totalSimilarity);

        var sizes = new int[listings.size()];
        var survivors = new ArrayList<>(listings);
        for (int n = 0; n < sizes.length; n++) {
            var listing = listings.get(n);
            int root = clusters.rootOf(n);
            sizes[root]++;
            if (listing.name().length() > survivors.get(root).name().length()) survivors.set(root, listing);
        }
        for (int root = 0; root < sizes.length; root++) {
            if (sizes[root] < 2) continue;
            hash.add(listings.get(root).id());
            hash.add(sizes[root]);
            hash.add(survivors.get(root).id());
            hash.addString(survivors.get(root).name());
        }
    }
}

// --- The feed

record Replacement(String from, String to) {}

static final List<Replacement> SHORT_FORMS = List.of(
        new Replacement("Street", "St."), new Replacement("Street", "Str"), new Replacement("Station", "Stn"),
        new Replacement("Market", "Mkt"), new Replacement("Bridge", "Brg"), new Replacement("Castle", "Cstl"));
static final List<Replacement> ACCENTS = List.of(new Replacement("a", "å"), new Replacement("o", "ø"), new Replacement("e", "é"), new Replacement("u", "ü"));

static String messyName(Rng rng, Screen screen) {
    var shortForm = SHORT_FORMS.get(rng.below(SHORT_FORMS.size()));
    var shortened = screen.name().replaceFirst(shortForm.from(), shortForm.to());
    var name = switch (rng.below(3)) {
        case 0 -> "%s %s (%s)".formatted(screen.venue(), shortened, screen.city());
        case 1 -> "%s, %s - %s".formatted(shortened, screen.city(), screen.venue());
        default -> "The %s screen, %s, %s".formatted(screen.venue(), shortened, screen.city());
    };
    int accent = rng.below(8);
    if (accent < ACCENTS.size()) name = name.replace(ACCENTS.get(accent).from(), ACCENTS.get(accent).to());
    name = switch (rng.below(4)) {
        case 0 -> name.toUpperCase(Locale.ROOT);
        case 1 -> name.toLowerCase(Locale.ROOT);
        default -> name;
    };
    int typo = rng.below(4);
    int at = rng.below(name.length() - 1);
    return switch (typo) {
        case 0 -> name.substring(0, at) + name.charAt(at + 1) + name.charAt(at) + name.substring(at + 2);
        case 1 -> name.substring(0, at) + name.substring(at + 1);
        default -> name;
    };
}

/** The id of an entry is its position, counted from 1. */
static List<Entry> makeFeed() {
    var rng = new Rng(55);
    var feed = new ArrayList<Entry>();
    for (var screen : Pool.make(20_000, 4)) {
        feed.add(new Entry(screen.name() + ", " + screen.city() + " " + screen.venue(), screen.lat(), screen.lon()));
        int copies = rng.below(3) == 0 ? 1 + rng.below(3) : 0;
        for (int n = 0; n < copies; n++) {
            feed.add(new Entry(messyName(rng, screen), screen.lat() + (rng.nextFloat() - 0.5) * 0.0012, screen.lon() + (rng.nextFloat() - 0.5) * 0.0012));
        }
    }
    for (int n = feed.size() - 1; n > 0; n--) Collections.swap(feed, n, rng.below(n + 1));
    return feed;
}

void main(String[] args) {
    var feed = makeFeed();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int first = rng.below(feed.size() - ENTRIES_PER_ITERATION);
        double threshold = 0.55 + rng.nextFloat() * 0.25;
        var listings = IntStream.range(first, first + ENTRIES_PER_ITERATION).mapToObj(n -> Listing.of(n + 1, feed.get(n))).toList();
        var linker = new Linker(listings, threshold);
        linker.linkAll();
        var hash = new Hash();
        linker.addTo(hash);
        return hash.value();
    });
}
