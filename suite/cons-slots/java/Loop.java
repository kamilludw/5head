import java.util.ArrayList;
import java.util.List;
import java.util.stream.IntStream;
import lib.Rng;

/**
 * A loop to fill: the last slot is followed by the first. At most 32 creatives, so that a set of them fits an integer.
 *
 * @param blockedCategories bit c is set if category c may not run on this screen
 */
record Loop(int[] slotSeconds, List<Creative> creatives, int blockedCategories, List<Exclusion> exclusions, List<Pin> pins) {
    private static final int ADVERTISERS = 16;
    /** The categories used here; few, so that they get in each other's way. */
    private static final int CATEGORIES = 12;
    private static final int[] LENGTHS = {10, 10, 10, 15, 15, 20};
    /** A creative may leave this much of its slot unused. */
    private static final int SLACK_SECONDS = 5;

    /**
     * @param most most plays in one pass of the loop
     * @param least least plays in one pass of the loop
     */
    record Creative(int advertiser, int category, int seconds, int most, int least) {
        boolean fits(int slotSeconds) {
            return slotSeconds >= seconds && slotSeconds <= seconds + SLACK_SECONDS;
        }
    }

    /** Two categories that may not share a loop. */
    record Exclusion(int a, int b) {
        boolean covers(Creative x, Creative y) {
            return x.category() == a && y.category() == b || x.category() == b && y.category() == a;
        }
    }

    record Pin(int slot, int creative) {}

    static Loop draw(Rng rng, int blockedCategories) {
        var slotSeconds = new int[20 + rng.below(9)];
        for (int slot = 0; slot < slotSeconds.length; slot++) slotSeconds[slot] = drawSeconds(rng);
        int loopsPerHour = 3600 / IntStream.of(slotSeconds).sum();
        var categories = new int[ADVERTISERS];
        for (int a = 0; a < ADVERTISERS; a++) categories[a] = rng.below(CATEGORIES);
        var creatives = new ArrayList<Creative>();
        for (int left = 24 + rng.below(9); left > 0; left--) {
            int advertiser = rng.below(ADVERTISERS);
            int seconds = drawSeconds(rng);
            int most = (10 + rng.below(30)) / loopsPerHour;
            int guaranteed = Math.max(rng.below(8) - 5, 0);
            int category = categories[advertiser];
            // Nobody guarantees plays that a cap or the screen forbids.
            int least = (blockedCategories >>> category & 1) == 1 ? 0 : Math.min(guaranteed, most);
            creatives.add(new Creative(advertiser, category, seconds, most, least));
        }
        var exclusions = new ArrayList<Exclusion>();
        for (int n = 0; n < 2; n++) {
            int category = rng.below(CATEGORIES);
            exclusions.add(new Exclusion(category, (category + 1 + rng.below(CATEGORIES - 1)) % CATEGORIES));
        }
        var pins = new ArrayList<Pin>();
        for (int left = rng.below(4); left > 0; left--) {
            int creative = rng.below(creatives.size());
            int slot = rng.below(slotSeconds.length);
            if (creatives.get(creative).fits(slotSeconds[slot]) && pins.stream().noneMatch(pin -> pin.slot() == slot)) pins.add(new Pin(slot, creative));
        }
        return new Loop(slotSeconds, creatives, blockedCategories, exclusions, pins);
    }

    private static int drawSeconds(Rng rng) {
        return LENGTHS[rng.below(LENGTHS.length)];
    }

    boolean mayRun(Creative creative) {
        return creative.most() > 0 && (blockedCategories >>> creative.category() & 1) == 0;
    }

    boolean excludes(Creative a, Creative b) {
        return exclusions.stream().anyMatch(exclusion -> exclusion.covers(a, b));
    }
}
