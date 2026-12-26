import java.nio.charset.StandardCharsets;
import java.util.Locale;
import lib.Rng;

final class Log {
    private Log() {}

    static byte[] make(int size) {
        var rng = new Rng(1);
        var text = new StringBuilder();
        int time = 0;
        while (text.length() < size) {
            time += rng.below(400);
            text.append(makeTime(time)).append(' ').append(makeEvent(rng)).append('\n');
        }
        return text.substring(0, size).getBytes(StandardCharsets.US_ASCII);
    }

    private static String makeTime(int ms) {
        int seconds = ms / 1000;
        int minutes = seconds / 60;
        int hours = minutes / 60;
        return String.format(
                Locale.US, "2026-10-%02dT%02d:%02d:%02d.%03dZ", 5 + hours / 24, hours % 24, minutes % 60, seconds % 60, ms % 1000);
    }

    /** Draws in the order of the line. */
    private static String makeEvent(Rng rng) {
        int kind = rng.below(10);
        var screen = String.format(Locale.US, "SCR-%06d", 1 + rng.below(3000));
        return switch (kind) {
            case 0, 1, 2, 3, 4, 5 -> String.format(
                    Locale.US, "INFO player %s played cmp-%03d for %d ms, loaded in %d ms",
                    screen, 1 + rng.below(80), 7800 + rng.below(8) * 1000 + rng.below(400), 20 + rng.below(300));
            case 6 -> String.format(Locale.US, "WARN player %s skipped cmp-%03d: creative is not in the cache", screen, 1 + rng.below(80));
            case 7 -> String.format(
                    Locale.US, "ERROR network %s lost its connection for %d ms, retry %d", screen, rng.below(90_000), 1 + rng.below(5));
            default -> String.format(
                    Locale.US, "INFO sync %s fetched %d files, %s bytes, etag %08x",
                    screen, 1 + rng.below(40), Integer.toUnsignedString(rng.next()), rng.next());
        };
    }
}
