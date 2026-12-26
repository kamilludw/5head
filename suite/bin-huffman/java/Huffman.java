import java.util.Arrays;

/** The lengths of the codes, four bits each, and then the codes. */
final class Huffman {
    static final int HEADER_SIZE = Code.SYMBOLS / 2;

    private Huffman() {}

    /** Encodes the bytes from {@code from} to {@code to}. */
    static byte[] encode(byte[] input, int from, int to) {
        var counts = new int[Code.SYMBOLS];
        for (int n = from; n < to; n++) counts[input[n] & 0xff]++;
        var lengths = Code.findLengths(counts);
        var codes = Code.assign(lengths);

        int totalBits = 0;
        for (int symbol = 0; symbol < counts.length; symbol++) totalBits += counts[symbol] * lengths[symbol];
        var output = new byte[HEADER_SIZE + (totalBits + 7) / 8];
        for (int n = 0; n < HEADER_SIZE; n++) output[n] = (byte) (lengths[2 * n] << 4 | lengths[2 * n + 1]);

        int size = HEADER_SIZE;
        int buffer = 0;
        int pending = 0;
        for (int n = from; n < to; n++) {
            int symbol = input[n] & 0xff;
            buffer = buffer << lengths[symbol] | codes[symbol];
            pending += lengths[symbol];
            while (pending >= 8) {
                pending -= 8;
                output[size++] = (byte) (buffer >>> pending);
            }
        }
        if (pending > 0) output[size] = (byte) (buffer << (8 - pending));
        return output;
    }

    static byte[] decode(byte[] packed, int originalSize) {
        var lengths = new byte[Code.SYMBOLS];
        for (int n = 0; n < HEADER_SIZE; n++) {
            lengths[2 * n] = (byte) (packed[n] >>> 4 & 15);
            lengths[2 * n + 1] = (byte) (packed[n] & 15);
        }
        var table = makeTable(lengths);

        var output = new byte[originalSize];
        int pos = HEADER_SIZE;
        int buffer = 0;
        int pending = 0;
        for (int n = 0; n < output.length; n++) {
            while (pending < Code.MAX_BITS) {
                buffer = buffer << 8 | (pos < packed.length ? packed[pos] & 0xff : 0);
                pos++;
                pending += 8;
            }
            int entry = table[buffer >>> (pending - Code.MAX_BITS) & (1 << Code.MAX_BITS) - 1];
            output[n] = (byte) (entry >>> 4);
            pending -= entry & 15;
        }
        return output;
    }

    /** For every 12 bits the symbol they start with, and in the low four bits the length of its code. */
    private static short[] makeTable(byte[] lengths) {
        var table = new short[1 << Code.MAX_BITS];
        var codes = Code.assign(lengths);
        for (int symbol = 0; symbol < codes.length; symbol++) {
            int length = lengths[symbol];
            if (length == 0) continue;
            int free = Code.MAX_BITS - length;
            Arrays.fill(table, codes[symbol] << free, codes[symbol] + 1 << free, (short) (symbol << 4 | length));
        }
        return table;
    }
}
