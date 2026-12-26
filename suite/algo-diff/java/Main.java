import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int DOCUMENTS = 8;
static final int LINES = 3000;
static final int CONTEXT = 3;
static final List<String> WORDS = List.of(
        "screen", "loop", "slot", "region", "street", "floor", "price", "window", "hour", "day", "list", "map",
        "when", "then", "else", "return", "set", "get", "from", "to", "count", "limit", "first", "last");

/** The old lines from {@code oldStart} up to {@code oldEnd} give way to those new ones. */
record Change(int oldStart, int oldEnd, int newStart, int newEnd) {}

enum Kind {
    KEEP(' '),
    DROP('-'),
    ADD('+');

    private final char prefix;

    Kind(char prefix) {
        this.prefix = prefix;
    }
}

record HunkLine(Kind kind, String text) {}

record Hunk(int oldStart, int oldCount, int newStart, int newCount, List<HunkLine> lines) {}

static String drawLine(Rng rng) {
    String indent = "  ".repeat(rng.below(4));
    return switch (rng.below(10)) {
        case 0 -> "";
        case 1 -> indent + "}";
        default -> IntStream.range(0, 2 + rng.below(6))
                .mapToObj(_ -> WORDS.get(rng.below(WORDS.size())))
                .collect(Collectors.joining(" ", indent, ""));
    };
}

static String makeDocument(Rng rng) {
    return IntStream.range(0, LINES).mapToObj(_ -> drawLine(rng)).collect(Collectors.joining("\n"));
}

/** Keeps empty lines at the end, which {@code split} would drop. */
static List<String> splitLines(String text) {
    return Arrays.asList(text.split("\n", -1));
}

static String revise(Rng rng, String text) {
    var lines = splitLines(text);
    var revised = new ArrayList<String>();
    for (int at = 0; at < lines.size(); at++) {
        int fate = rng.below(100);
        if (fate < 3) continue;
        if (fate == 9) {
            at += rng.below(20);
            continue;
        }
        int fresh = fate < 9 ? 1 : fate == 10 ? 1 + rng.below(20) : 0;
        for (int n = 0; n < fresh; n++) revised.add(drawLine(rng));
        if (fate >= 6) revised.add(lines.get(at));
    }
    return String.join("\n", revised);
}

/** Equal lines get equal numbers. */
static int[] numberLines(List<String> lines, Map<String, Integer> numbers) {
    var numbered = new int[lines.size()];
    for (int n = 0; n < numbered.length; n++) numbered[n] = numbers.computeIfAbsent(lines.get(n), _ -> numbers.size());
    return numbered;
}

/** How far each diagonal {@code k = x - y} got in the old version; diagonal 0 is in the middle. */
record Reach(int centre, int[] furthest) {
    Reach(int centre) {
        this(centre, new int[2 * centre + 1]);
    }

    int at(int k) {
        return furthest[centre + k];
    }

    void set(int k, int x) {
        furthest[centre + k] = x;
    }

    /** A copy of the diagonals from {@code -d} to {@code d}. */
    Reach window(int d) {
        return new Reach(d, Arrays.copyOfRange(furthest, centre - d, centre + d + 1));
    }

    /** Whether the best way to diagonal k in round d adds a line, coming from {@code k + 1}. */
    boolean comesByAdding(int k, int d) {
        return k == -d || k != d && at(k - 1) < at(k + 1);
    }
}

/** Myers' greedy algorithm: for each round but the last, how far the diagonals got. */
static List<Reach> findRounds(int[] oldLines, int[] newLines) {
    var rounds = new ArrayList<Reach>();
    var reach = new Reach(oldLines.length + newLines.length + 1);
    for (int d = 0; ; d++) {
        for (int k = -d; k <= d; k += 2) {
            int x = reach.comesByAdding(k, d) ? reach.at(k + 1) : reach.at(k - 1) + 1;
            int y = x - k;
            while (x < oldLines.length && y < newLines.length && oldLines[x] == newLines[y]) {
                x++;
                y++;
            }
            reach.set(k, x);
            if (x >= oldLines.length && y >= newLines.length) return rounds;
        }
        rounds.add(reach.window(d));
    }
}

/** Follows the rounds back from the end of both versions. */
static List<Change> findChanges(List<Reach> rounds, int oldLength, int newLength) {
    var changes = new ArrayList<Change>();
    int k = oldLength - newLength;
    for (int d = rounds.size(); d > 0; d--) {
        var reach = rounds.get(d - 1);
        boolean isAdded = reach.comesByAdding(k, d);
        k += isAdded ? 1 : -1;
        int oldStart = reach.at(k);
        int newStart = oldStart - k;
        int oldEnd = isAdded ? oldStart : oldStart + 1;
        int newEnd = isAdded ? newStart + 1 : newStart;
        if (!changes.isEmpty() && changes.getLast().oldStart == oldEnd && changes.getLast().newStart == newEnd) {
            var next = changes.removeLast();
            changes.add(new Change(oldStart, next.oldEnd, newStart, next.newEnd));
        } else {
            changes.add(new Change(oldStart, oldEnd, newStart, newEnd));
        }
    }
    return changes.reversed();
}

static void addLines(List<HunkLine> lines, Kind kind, List<String> from) {
    for (var text : from) lines.add(new HunkLine(kind, text));
}

static Hunk makeHunk(List<Change> changes, List<String> oldLines, List<String> newLines) {
    var lines = new ArrayList<HunkLine>();
    var first = changes.getFirst();
    int before = Math.min(first.oldStart, CONTEXT);
    int oldStart = first.oldStart - before;
    int at = oldStart;
    int dropped = 0;
    int added = 0;
    for (var change : changes) {
        addLines(lines, Kind.KEEP, oldLines.subList(at, change.oldStart));
        addLines(lines, Kind.DROP, oldLines.subList(change.oldStart, change.oldEnd));
        addLines(lines, Kind.ADD, newLines.subList(change.newStart, change.newEnd));
        dropped += change.oldEnd - change.oldStart;
        added += change.newEnd - change.newStart;
        at = change.oldEnd;
    }
    addLines(lines, Kind.KEEP, oldLines.subList(at, Math.min(at + CONTEXT, oldLines.size())));
    return new Hunk(oldStart, lines.size() - added, first.newStart - before, lines.size() - dropped, lines);
}

static List<Hunk> makeHunks(List<Change> changes, List<String> oldLines, List<String> newLines) {
    var hunks = new ArrayList<Hunk>();
    int start = 0;
    for (int n = 1; n <= changes.size(); n++) {
        if (n < changes.size() && changes.get(n).oldStart - changes.get(n - 1).oldEnd <= 2 * CONTEXT) continue;
        hunks.add(makeHunk(changes.subList(start, n), oldLines, newLines));
        start = n;
    }
    return hunks;
}

static String formatPatch(List<Hunk> hunks) {
    var text = new StringBuilder();
    for (var hunk : hunks) {
        text.append("@@ -").append(hunk.oldStart + 1).append(',').append(hunk.oldCount)
                .append(" +").append(hunk.newStart + 1).append(',').append(hunk.newCount).append(" @@\n");
        for (var line : hunk.lines) text.append(line.kind.prefix).append(line.text).append('\n');
    }
    return text.toString();
}

static List<String> applyPatch(List<String> oldLines, List<Hunk> hunks) {
    var result = new ArrayList<String>();
    int at = 0;
    for (var hunk : hunks) {
        result.addAll(oldLines.subList(at, hunk.oldStart));
        at = hunk.oldStart;
        for (var line : hunk.lines) {
            if (line.kind != Kind.ADD) {
                if (at == oldLines.size() || !oldLines.get(at).equals(line.text)) {
                    throw new IllegalStateException("the patch does not fit at line " + (at + 1));
                }
                at++;
            }
            if (line.kind != Kind.DROP) result.add(line.text);
        }
    }
    result.addAll(oldLines.subList(at, oldLines.size()));
    return result;
}

void main(String[] args) {
    var documents = IntStream.rangeClosed(1, DOCUMENTS).mapToObj(seed -> makeDocument(new Rng(seed))).toList();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (String text : documents) {
            String revised = revise(rng, text);
            var oldLines = splitLines(text);
            var newLines = splitLines(revised);

            var numbers = new HashMap<String, Integer>();
            var oldNumbers = numberLines(oldLines, numbers);
            var rounds = findRounds(oldNumbers, numberLines(newLines, numbers));
            var hunks = makeHunks(findChanges(rounds, oldLines.size(), newLines.size()), oldLines, newLines);
            var patch = formatPatch(hunks).getBytes(StandardCharsets.UTF_8);
            if (!String.join("\n", applyPatch(oldLines, hunks)).equals(revised)) {
                throw new IllegalStateException("the patch does not lead to the new version");
            }

            hash.add(rounds.size());
            for (var hunk : hunks) {
                hash.add(hunk.oldStart);
                hash.add(hunk.oldCount);
                hash.add(hunk.newStart);
                hash.add(hunk.newCount);
            }
            hash.add(patch.length);
            if (i % 8 == 7) hash.addBytes(patch);
        }
        return hash.value();
    });
}
