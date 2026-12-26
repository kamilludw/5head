import java.util.List;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Rng;

// Arguments are evaluated from left to right, which is the order of the draws.
final class Log {
    private static final List<String> LEVELS = List.of("DEBUG", "INFO", "WARN", "ERROR");
    private static final List<String> CURRENCIES = List.of("EUR", "GBP", "SEK");
    private static final List<String> DOMAINS = List.of("ads.example", "cdn.example.net", "media-hub.example", "play.example.org", "signs.example.com");
    private static final List<String> WORDS = List.of(
            "api", "arcade", "assets", "bright", "corner", "creative", "daily", "feed", "harbour", "live", "lobby", "market",
            "metro", "north", "panel", "plan", "report", "screen", "station", "v2");

    private Log() {}

    static String makeLine(Rng rng) {
        return "%s %s %s\n".formatted(makeDate(rng), pick(rng, LEVELS), makeText(rng));
    }

    private static String pick(Rng rng, List<String> from) {
        return from.get(rng.below(from.size()));
    }

    private static String makeText(Rng rng) {
        return switch (rng.below(8)) {
            case 0 -> "GET %s from %s took %d ms".formatted(makeUrl(rng), makeIp(rng), rng.below(900));
            case 1 -> "bid %s for %s %s %s".formatted(makePrice(rng), makeIp(rng), makeTag(rng), makeTag(rng));
            case 2 -> "mail from %s to %s sent".formatted(makeEmail(rng), makeEmail(rng));
            case 3 -> "invoice %d total %s due %s".formatted(rng.below(100_000), makePrice(rng), makeDate(rng));
            case 4 -> "player %s restarted, version 4.%d.%d build %d".formatted(makeIp(rng), rng.below(20), rng.below(100), rng.below(10_000));
            case 5 -> "redirect %s to %s".formatted(makePage(rng), makeUrl(rng));
            case 6 -> "skipped #%d, not a price: EUR %d, not an address: %d@ or 1.2.3".formatted(rng.below(100), rng.below(500), rng.below(1000));
            default -> "queue has %d entries, %d screens are waiting".formatted(rng.below(5000), rng.below(300));
        };
    }

    private static String makeDate(Rng rng) {
        return "2026-%02d-%02dT%02d:%02d:%02dZ".formatted(1 + rng.below(12), 1 + rng.below(28), rng.below(24), rng.below(60), rng.below(60));
    }

    private static String makePage(Rng rng) {
        var page = new StringBuilder(rng.below(5) == 0 ? "http" : "https");
        page.append("://").append(pick(rng, WORDS)).append('.').append(pick(rng, DOMAINS));
        int parts = 1 + rng.below(3);
        for (int n = 0; n < parts; n++) page.append('/').append(pick(rng, WORDS));
        return page.toString();
    }

    private static String makeUrl(Rng rng) {
        return makePage(rng) + IntStream.range(0, 1 + rng.below(4))
                .mapToObj(_ -> pick(rng, WORDS) + "=" + rng.below(1000))
                .collect(Collectors.joining("&", "?", ""));
    }

    private static String makeEmail(Rng rng) {
        return pick(rng, WORDS) + (rng.below(2) == 0 ? '.' : '+') + pick(rng, WORDS) + '@' + pick(rng, DOMAINS);
    }

    private static String makePrice(Rng rng) {
        return "%s %d.%02d".formatted(pick(rng, CURRENCIES), rng.below(5000), rng.below(100));
    }

    private static String makeIp(Rng rng) {
        return "%d.%d.%d.%d".formatted(rng.below(300), rng.below(300), rng.below(300), rng.below(300));
    }

    private static String makeTag(Rng rng) {
        return "#%s_%d".formatted(pick(rng, WORDS), rng.below(20));
    }
}
