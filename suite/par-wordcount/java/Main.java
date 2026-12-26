import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executors;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int TEXT_BYTES = 20_000_000;
static final int THREADS = 4;
static final int PART_BYTES = 4_000_000;
static final int VOCABULARY = 100_000;
static final int TOP = 1000;

static final List<String> SYLLABLES = List.of(
        "ba", "con", "de", "el", "fi", "gra", "ho", "in", "ju", "ker", "lo", "men",
        "na", "or", "pla", "que", "ri", "sta", "tion", "un", "ver", "wi", "yo", "zen");

static final Comparator<Map.Entry<String, Integer>> MOST_FREQUENT_FIRST =
        Map.Entry.<String, Integer>comparingByValue(Comparator.reverseOrder()).thenComparing(Map.Entry.comparingByKey());

static String makeWord(Rng rng) {
    var word = new StringBuilder();
    int syllables = 1 + rng.below(4);
    for (int n = 0; n < syllables; n++) word.append(SYLLABLES.get(rng.below(24)));
    return word.toString();
}

static byte[] makeText(Rng rng) {
    var vocabulary = Stream.generate(() -> makeWord(rng)).limit(VOCABULARY).toList();
    var text = new StringBuilder();
    boolean startsSentence = true;
    while (text.length() < TEXT_BYTES) {
        double u = rng.nextFloat();
        var word = vocabulary.get((int) (u * u * u * VOCABULARY));
        boolean isCapitalised = startsSentence || rng.below(20) == 0;
        text.append(isCapitalised ? Character.toUpperCase(word.charAt(0)) : word.charAt(0)).append(word, 1, word.length());
        int next = rng.below(16);
        startsSentence = next == 1;
        text.append(switch (next) {
            case 0 -> ", ";
            case 1 -> ". ";
            case 2 -> "-";
            case 3 -> "\n";
            case 4 -> " " + rng.below(1000) + " ";
            default -> " ";
        });
    }
    return text.toString().getBytes(StandardCharsets.US_ASCII);
}

static boolean isLetter(int character) {
    int lower = character | 0x20;
    return lower >= 'a' && lower <= 'z';
}

/** The first place from {@code at} on that is not inside a word. */
static int findCut(byte[] text, int at) {
    int cut = at;
    while (cut < text.length && isLetter(text[cut])) cut++;
    return cut;
}

static Map<String, Integer> countWords(byte[] bytes, int from, int to) {
    var counts = new HashMap<String, Integer>();
    var text = new String(bytes, from, to - from, StandardCharsets.US_ASCII).toLowerCase(Locale.ROOT);
    int start = 0;
    for (int at = 0; at <= text.length(); at++) {
        if (at < text.length() && isLetter(text.charAt(at))) continue;
        if (at > start) counts.merge(text.substring(start, at), 1, Integer::sum);
        start = at + 1;
    }
    return counts;
}

void main(String[] args) {
    var text = makeText(new Rng(1));

    try (var threads = Executors.newFixedThreadPool(THREADS)) {
        Bench.run(args, i -> {
            int start = new Rng(i).below(TEXT_BYTES - THREADS * PART_BYTES + 1);
            var counting = IntStream.range(0, THREADS).mapToObj(t -> {
                int from = findCut(text, start + t * PART_BYTES);
                int to = findCut(text, start + (t + 1) * PART_BYTES);
                return CompletableFuture.supplyAsync(() -> countWords(text, from, to), threads);
            }).toList();

            var totals = new HashMap<String, Integer>();
            for (var counts : counting) counts.join().forEach((word, count) -> totals.merge(word, count, Integer::sum));
            var ranked = new ArrayList<>(totals.entrySet());
            ranked.sort(MOST_FREQUENT_FIRST);

            var hash = new Hash();
            hash.add(totals.values().stream().mapToInt(Integer::intValue).sum());
            hash.add(ranked.size());
            for (var entry : ranked.subList(0, TOP)) {
                hash.addString(entry.getKey());
                hash.add(entry.getValue());
            }
            return hash.value();
        });
    }
}
