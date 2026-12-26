import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.PriorityQueue;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Rng;

static final int WORD_COUNT = 20_000;
static final int TEXT_COUNT = 30_000;
static final int LIVE_COUNT = 20_000;
static final List<String> SYLLABLES = List.of("ba", "cor", "den", "el", "fi", "gra", "hu", "in", "jo", "kel", "li", "mon", "ne", "or", "pa", "qui", "ra", "sto", "ti", "ul", "ver", "wa", "xe", "zo");
static final List<String> SEPARATORS = List.of(" ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", ", ", ". ", "-");

record Posting(int doc, int count) {
    static final Comparator<Posting> BY_DOC = Comparator.comparingInt(Posting::doc);
}

record Result(int doc, double score) {
    static final Comparator<Result> BEST_FIRST = Comparator.comparingDouble(Result::score).reversed().thenComparingInt(Result::doc);
}

static final class Index {
    private static final double K1 = 1.2;
    private static final double B = 0.75;

    private final Map<String, List<Posting>> postings = new HashMap<>();
    private final Map<Integer, Integer> lengths = new HashMap<>();
    private int totalLength;

    int termCount() {
        return postings.size();
    }

    int totalLength() {
        return totalLength;
    }

    /** {@code doc} must be higher than any before it. */
    void add(int doc, String text) {
        var tokens = tokenise(text);
        var counts = new HashMap<String, Integer>();
        for (var token : tokens) counts.merge(token, 1, Integer::sum);
        counts.forEach((term, count) -> postings.computeIfAbsent(term, _ -> new ArrayList<>()).add(new Posting(doc, count)));
        lengths.put(doc, tokens.size());
        totalLength += tokens.size();
    }

    /** {@code text} must be what the document was added with. */
    void remove(int doc, String text) {
        var tokens = tokenise(text);
        for (var term : new HashSet<>(tokens)) {
            var list = postings.get(term);
            list.remove(Collections.binarySearch(list, new Posting(doc, 0), Posting.BY_DOC));
            if (list.isEmpty()) postings.remove(term);
        }
        lengths.remove(doc);
        totalLength -= tokens.size();
    }

    List<Result> search(String query, int limit) {
        double docCount = lengths.size();
        double average = totalLength / docCount;
        var scores = new HashMap<Integer, Double>();
        for (var term : new LinkedHashSet<>(tokenise(query))) {
            var list = postings.get(term);
            if (list == null) continue;
            double df = list.size();
            double idf = Maths.ln(1 + (docCount - df + 0.5) / (df + 0.5));
            for (var posting : list) {
                double count = posting.count;
                double norm = K1 * (1 - B + B * lengths.get(posting.doc) / average);
                scores.merge(posting.doc, idf * (count * (K1 + 1)) / (count + norm), Double::sum);
            }
        }
        return takeBest(scores, limit);
    }

    private static List<Result> takeBest(Map<Integer, Double> scores, int limit) {
        var worstFirst = new PriorityQueue<>(limit, Result.BEST_FIRST.reversed());
        scores.forEach((doc, score) -> {
            var result = new Result(doc, score);
            if (worstFirst.size() == limit) {
                if (Result.BEST_FIRST.compare(result, worstFirst.peek()) > 0) return;
                worstFirst.poll();
            }
            worstFirst.add(result);
        });
        return worstFirst.stream().sorted(Result.BEST_FIRST).toList();
    }

    /** The runs of ASCII letters and digits, in lower case. */
    private static List<String> tokenise(String text) {
        var lower = text.toLowerCase(Locale.ROOT);
        var tokens = new ArrayList<String>();
        int start = 0;
        for (int at = 0; at <= lower.length(); at++) {
            if (at < lower.length() && isLetterOrDigit(lower.charAt(at))) continue;
            if (at > start) tokens.add(lower.substring(start, at));
            start = at + 1;
        }
        return tokens;
    }

    private static boolean isLetterOrDigit(char c) {
        return c >= 'a' && c <= 'z' || c >= '0' && c <= '9';
    }
}

static String makeWord(Rng rng) {
    var word = new StringBuilder();
    for (int left = 2 + rng.below(3); left > 0; left--) word.append(SYLLABLES.get(rng.below(24)));
    return word.toString();
}

static String makeText(Rng rng, String[] words, int count) {
    var text = new StringBuilder();
    for (int n = 0; n < count; n++) {
        double u = rng.nextFloat();
        var word = words[(int) (u * u * u * WORD_COUNT)];
        if (rng.below(8) == 0) text.append(Character.toUpperCase(word.charAt(0))).append(word, 1, word.length());
        else text.append(word);
        if (n < count - 1) text.append(SEPARATORS.get(rng.below(16)));
    }
    return text.toString();
}

void main(String[] args) {
    var wordRng = new Rng(1);
    var words = new String[WORD_COUNT];
    Arrays.setAll(words, _ -> makeWord(wordRng));
    var textRng = new Rng(2);
    var texts = new String[TEXT_COUNT];
    Arrays.setAll(texts, _ -> makeText(textRng, words, 20 + textRng.below(80)));
    var index = new Index();
    var live = new int[LIVE_COUNT];
    for (int doc = 0; doc < LIVE_COUNT; doc++) {
        index.add(doc, texts[doc]);
        live[doc] = doc;
    }

    Bench.run(args, i -> {
        var rng = new Rng(i + 10);
        var hash = new Hash();
        int nextDoc = LIVE_COUNT + i * 100;
        for (int n = 0; n < 100; n++) {
            int slot = rng.below(LIVE_COUNT);
            int old = live[slot];
            index.remove(old, texts[old % TEXT_COUNT]);
            index.add(nextDoc, texts[nextDoc % TEXT_COUNT]);
            live[slot] = nextDoc++;
        }
        for (int n = 0; n < 60; n++) {
            var results = index.search(makeText(rng, words, 3), 10);
            hash.add(results.size());
            for (var result : results) {
                hash.add(result.doc);
                hash.addFloat(result.score);
            }
        }
        hash.add(index.termCount());
        hash.add(index.totalLength());
        return hash.value();
    });
}
