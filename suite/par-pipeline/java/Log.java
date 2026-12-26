import java.util.HexFormat;
import java.util.List;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import lib.Hash;
import lib.Rng;
import lib.Screen;

/** Makes the log, block by block. */
final class Log {
    static final int BLOCKS = 600;
    static final int BLOCK_LINES = 500;
    static final int CAMPAIGNS = 400;

    private final List<Screen> screens;
    private final Rng rng = new Rng(3);
    private int time = 1_790_000_000;

    private Log(List<Screen> screens) {
        this.screens = screens;
    }

    /** Blocks of lines, as text. */
    static List<String> make(List<Screen> screens) {
        return Stream.generate(new Log(screens)::makeBlock).limit(BLOCKS).toList();
    }

    static String campaignName(int n) {
        return "cmp-%03d".formatted(n);
    }

    static int sign(String screen, String campaign, int time, int shownMs) {
        var hash = new Hash();
        hash.addString(screen);
        hash.addString(campaign);
        hash.add(time);
        hash.add(shownMs);
        return hash.value();
    }

    /** Eight hexadecimal digits. */
    static String formatSignature(int signature) {
        return HexFormat.of().toHexDigits(signature);
    }

    private String makeBlock() {
        return Stream.generate(this::makeLine).limit(BLOCK_LINES).collect(Collectors.joining("\n"));
    }

    private String makeLine() {
        time += rng.below(6);
        double u = rng.nextFloat();
        var screen = screens.get((int) (u * u * screens.size())).code();
        var campaign = campaignName(rng.below(CAMPAIGNS));
        int shownMs = 1000 + rng.below(14_000);
        var status = rng.below(50) == 0 ? "failed" : "ok";
        int damage = rng.below(60);
        if (damage == 2) screen = "SCR-999999";
        int signature = sign(screen, campaign, time, shownMs);
        if (damage == 1) signature ^= 1;
        var line = time + "|" + screen + "|" + campaign + "|" + shownMs + "|" + status + "|" + formatSignature(signature);
        return damage == 0 ? line.substring(0, rng.below(line.length())) : line;
    }
}
