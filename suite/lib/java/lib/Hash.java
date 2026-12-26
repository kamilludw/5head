package lib;

/** FNV-1a over 32-bit words. */
public final class Hash {
    private int state = 0x811c9dc5;

    public int value() {
        return state;
    }

    /** The low 32 bits of a {@code long} are {@code (int) n}. */
    public void add(int n) {
        state = (state ^ n) * 0x01000193;
    }

    /** The exact bits. */
    public void addFloat(double x) {
        long bits = Double.doubleToRawLongBits(x);
        add((int) (bits >>> 32));
        add((int) bits);
    }

    /** Every code point, then their number. */
    public void addString(String s) {
        int length = 0;
        for (int i = 0; i < s.length(); length++) {
            int point = s.codePointAt(i);
            add(point);
            i += Character.charCount(point);
        }
        add(length);
    }

    /** Every byte, then their number. */
    public void addBytes(byte[] bytes) {
        for (byte b : bytes) add(b & 0xff);
        add(bytes.length);
    }
}
