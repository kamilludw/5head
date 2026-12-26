import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.regex.Pattern;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int TEXTS = 5;
static final int LINES = 8000;
static final int CODE_WIDTH = 8;
static final int NAME_WIDTH = 32;

static final List<String> NAME_WORDS = List.of(
        "HARBOUR", "station", "mARKET", "café", "Straße", "été", "garden", "QUEEN", "north", "bRidge", "Ærø", "MILL",
        "señora", "church", "KÖNIG", "arcade", "über", "terminal", "EAST", "øst", "platform", "Tower", "lÅNG", "exit");
static final List<String> CITIES = List.of("Barcor", "Dunel", "Fengar", "Holing", "Jorkir", "Lunmar", "Noros", "Pelquin", "Rossund", "Torul", "Verwick", "Yarzel");
static final List<String> REGIONS = List.of("North", "East", "South", "West", "Central", "Coast", "Hills", "Islands");
static final List<String> ASCII_WORDS = List.of(
        "the", "screen", "shows", "new", "offers", "every", "morning", "and", "news", "at", "night", "before", "trains", "leave",
        "for", "city", "centre", "with", "fresh", "coffee", "near", "platform", "open", "until", "late", "weekend", "tickets",
        "from", "today", "only");
static final List<String> LATIN_WORDS = List.of("café", "crème", "brûlée", "smørrebrød", "naïve", "garçon", "señor", "für", "grün", "größe", "dès", "à");
static final List<String> EMOJI = List.of("🎉", "🚆", "☕", "🎬", "🍕", "👍🏽");
static final List<String> TAGS = List.of("24h", "indoor", "outdoor", "transit", "premium", "food", "night", "tourist", "corner", "roadside");
static final List<String> REPLACEMENTS = List.of("big", "très", "evening", "🌙", "x", "fjord");
static final List<String> MESSAGE_WORDS = Stream.concat(ASCII_WORDS.stream(), LATIN_WORDS.stream()).toList();

static final Pattern SPACES = Pattern.compile(" +");
static final Comparator<Row> BY_PLACE_AND_CODE = Comparator.comparing(Row::city).thenComparing(Row::region).thenComparing(Row::code);

record Row(String city, String region, String code, String text) {}

static String pick(Rng rng, List<String> words) {
    return words.get(rng.below(words.size()));
}

static String joinPicked(Rng rng, List<String> words, int count, String separator) {
    return IntStream.range(0, count).mapToObj(_ -> pick(rng, words)).collect(Collectors.joining(separator));
}

static String makeMessage(Rng rng) {
    var message = new StringBuilder();
    int count = 10 + rng.below(12);
    for (int n = 0; n < count; n++) {
        var words = switch (rng.below(12)) {
            case 0 -> EMOJI;
            case 1, 2, 3 -> LATIN_WORDS;
            default -> ASCII_WORDS;
        };
        message.append(pick(rng, words)).append(rng.below(6) == 0 ? "  " : " ");
    }
    return message.toString().stripTrailing();
}

static String makeLine(Rng rng, int n) {
    String code = "SCR-" + (n * 7 + rng.below(7));
    String name = joinPicked(rng, NAME_WORDS, 2 + rng.below(4), " ");
    String place = pick(rng, CITIES) + ", " + pick(rng, REGIONS);
    String message = makeMessage(rng);
    String tags = joinPicked(rng, TAGS, rng.below(6), ", ");
    return Stream.of(code, name, place, message, tags)
            .map(field -> " ".repeat(rng.below(3)) + field + " ".repeat(rng.below(3)))
            .collect(Collectors.joining(";"));
}

static String makeText(Rng rng) {
    return IntStream.range(0, LINES).mapToObj(n -> makeLine(rng, n)).collect(Collectors.joining("\n"));
}

/** Only ASCII letters change. */
static String titleCase(String text) {
    var chars = text.toCharArray();
    boolean startsWord = true;
    for (int i = 0; i < chars.length; i++) {
        char c = chars[i];
        if (startsWord && c >= 'a' && c <= 'z') chars[i] = Character.toUpperCase(c);
        else if (!startsWord && c >= 'A' && c <= 'Z') chars[i] = Character.toLowerCase(c);
        startsWord = c == ' ';
    }
    return new String(chars);
}

/** The limit is in code points. */
static String truncate(String text, int limit) {
    if (text.codePointCount(0, text.length()) <= limit) return text;
    return text.substring(0, text.offsetByCodePoints(0, limit)) + "…";
}

static String tidyMessage(String message, String word, String replacement, int limit) {
    var words = Arrays.asList(SPACES.split(message.replace(word, replacement)));
    return truncate(String.join(" ", words.reversed()), limit);
}

static int countOccurrences(String text, String word) {
    int count = 0;
    for (int at = text.indexOf(word); at >= 0; at = text.indexOf(word, at + word.length())) count++;
    return count;
}

/** Keeps empty parts at the end, which {@code split} would drop. */
static String[] splitTrimmed(String text, String separator) {
    var parts = text.split(separator, -1);
    for (int i = 0; i < parts.length; i++) parts[i] = parts[i].strip();
    return parts;
}

static Row tidyLine(String[] fields, String word, String replacement, int limit) {
    String digits = fields[0].substring(4);
    String code = "0".repeat(Math.max(CODE_WIDTH - digits.length(), 0)) + digits;
    String name = titleCase(fields[1]);
    name += " ".repeat(Math.max(NAME_WIDTH - name.length(), 0));
    int comma = fields[2].indexOf(',');
    String city = fields[2].substring(0, comma);
    String region = fields[2].substring(comma + 1).strip();
    String message = tidyMessage(fields[3], word, replacement, limit);
    String tags = String.join("|", splitTrimmed(fields[4], ","));
    return new Row(city, region, code, String.join(";", code, name, message, tags));
}

void main(String[] args) {
    var texts = IntStream.rangeClosed(1, TEXTS).mapToObj(seed -> makeText(new Rng(seed))).toList();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        String text = pick(rng, texts);
        String word = pick(rng, MESSAGE_WORDS);
        String replacement = pick(rng, REPLACEMENTS);
        int limit = 30 + rng.below(60);

        int messagesWithWord = 0;
        var rows = new ArrayList<Row>();
        for (String line : text.split("\n")) {
            var fields = splitTrimmed(line, ";");
            if (fields[3].contains(word)) messagesWithWord++;
            rows.add(tidyLine(fields, word, replacement, limit));
        }
        rows.sort(BY_PLACE_AND_CODE);
        var output = new ArrayList<String>();
        String city = "";
        String region = "";
        for (var row : rows) {
            if (!row.city().equals(city) || !row.region().equals(region)) {
                city = row.city();
                region = row.region();
                output.add("# " + region + "/" + city);
            }
            output.add(row.text());
        }

        var hash = new Hash();
        hash.add(countOccurrences(text, word));
        hash.add(messagesWithWord);
        var bytes = String.join("\n", output).getBytes(StandardCharsets.UTF_8);
        if (i % 8 == 7) hash.addBytes(bytes);
        else hash.add(bytes.length);
        return hash.value();
    });
}
