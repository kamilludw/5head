package lib;

/** xorshift32. An {@code int} holds the unsigned state. */
public final class Rng {
    private int state;

    public Rng(int seed) {
        // Spread small seeds, and avoid the one state xorshift never leaves.
        int spread = (seed + 1) * 0x9e3779b1;
        state = spread == 0 ? 1 : spread;
    }

    public int next() {
        int s = state;
        s ^= s << 13;
        s ^= s >>> 17;
        s ^= s << 5;
        state = s;
        return s;
    }

    /** An integer in [0, n). */
    public int below(int n) {
        return Integer.remainderUnsigned(next(), n);
    }

    /** A double in [0, 1). */
    public double nextFloat() {
        return Integer.toUnsignedLong(next()) / 4294967296.0;
    }
}
