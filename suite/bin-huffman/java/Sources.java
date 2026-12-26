import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import lib.Rng;

final class Sources {
    static final int SIZE = 524_288;

    private Sources() {}

    static List<byte[]> make() {
        var rng = new Rng(1);
        return List.of(makeText(rng), makeResiduals(rng), makeHex(rng), makeMask(rng));
    }

    private static byte[] makeText(Rng rng) {
        var text = new StringBuilder();
        while (text.length() < SIZE) {
            text.append(String.format(
                    Locale.US, "%02d:%02d SCR-%06d played cmp-%03d for %d ms\n",
                    rng.below(24), rng.below(60), rng.below(3000), rng.below(80), 7800 + rng.below(9000)));
        }
        return text.substring(0, SIZE).getBytes(StandardCharsets.US_ASCII);
    }

    /** Each group of 16 values is half as common as the one before. */
    private static byte[] makeResiduals(Rng rng) {
        var residuals = new byte[SIZE];
        for (int n = 0; n < SIZE; n++) {
            int group = Math.min(Integer.numberOfLeadingZeros(rng.next()), 15);
            residuals[n] = (byte) (16 * group + rng.below(16));
        }
        return residuals;
    }

    private static byte[] makeHex(Rng rng) {
        var digits = new byte[SIZE];
        for (int n = 0; n < SIZE; n++) digits[n] = (byte) "0123456789abcdef".charAt(rng.below(16));
        return digits;
    }

    private static byte[] makeMask(Rng rng) {
        var mask = new byte[SIZE];
        for (int from = 0; from < SIZE; ) {
            int to = Math.min(from + 1 + rng.below(50_000), SIZE);
            Arrays.fill(mask, from, to, (byte) (255 * rng.below(2)));
            from = to;
        }
        return mask;
    }
}
