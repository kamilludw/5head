import lib.Rng;

/** Runs of code points as UTF-8, with a damaged sequence here and there. */
final class Source {
    /** More bytes than a run and the damage behind it can have. */
    private static final int LONGEST_RUN = 64;

    private final Rng rng;

    private Source(Rng rng) {
        this.rng = rng;
    }

    /** At least {@code size} bytes. */
    static byte[] make(Rng rng, int size) {
        var source = new Source(rng);
        var bytes = new byte[size + LONGEST_RUN];
        int at = 0;
        while (at < size) {
            for (int codePoint : source.drawRun()) at = Utf.writeUtf8(bytes, at, codePoint);
            if (rng.below(8) != 0) continue;
            for (int value : source.drawDamage()) bytes[at++] = (byte) value;
        }
        return bytes;
    }

    private int[] drawRun() {
        int kind = rng.below(20);
        if (kind < 12) return drawRun(4 + rng.below(12), 0x20, 95);
        if (kind < 16) return drawRun(1 + rng.below(4), 0x80, 0x780);
        if (kind < 19) return drawRun(1 + rng.below(6), 0x800, 0xf000);
        return drawRun(1 + rng.below(3), 0x10000, 0x100000);
    }

    private int[] drawRun(int length, int first, int count) {
        var run = new int[length];
        for (int n = 0; n < length; n++) {
            int codePoint = between(first, count);
            // Skip the surrogates.
            run[n] = codePoint >= 0xd800 && codePoint < 0x10000 ? codePoint + 0x800 : codePoint;
        }
        return run;
    }

    private int[] drawDamage() {
        return switch (rng.below(8)) {
            case 0 -> new int[] {continuation()};
            case 1 -> new int[] {0xe1, continuation()};
            case 2 -> new int[] {0xf1, continuation(), continuation()};
            case 3 -> new int[] {0xc0, continuation()};
            case 4 -> new int[] {0xe0, between(0x80, 32), continuation()};
            case 5 -> new int[] {0xed, between(0xa0, 32), continuation()};
            case 6 -> new int[] {0xf4, between(0x90, 48), continuation(), continuation()};
            default -> new int[] {between(0xf5, 11)};
        };
    }

    private int between(int first, int count) {
        return first + rng.below(count);
    }

    private int continuation() {
        return between(0x80, 64);
    }
}
