import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteOrder;
import java.util.Arrays;

/** The LZ4 block format. */
final class Lz {
    private static final int TABLE_BITS = 14;
    private static final int MIN_MATCH = 4;
    private static final int MAX_OFFSET = 65_535;
    // The format wants the end of a block free of matches.
    private static final int LAST_MATCH_START = 12;
    private static final int LAST_LITERALS = 5;

    /** Four bytes of an array as one number. */
    private static final VarHandle WORD = MethodHandles.byteArrayViewVarHandle(int[].class, ByteOrder.LITTLE_ENDIAN);

    private Lz() {}

    /** The first {@code size} bytes count. */
    record Packed(byte[] bytes, int size) {}

    /** Compresses the bytes from {@code from} to {@code to}. */
    static Packed compress(byte[] input, int from, int to) {
        var table = new int[1 << TABLE_BITS];
        Arrays.fill(table, -1);
        int inputSize = to - from;
        var output = new Output(inputSize + inputSize / 255 + 16);
        int literals = from;
        int pos = from;
        while (pos + LAST_MATCH_START <= to) {
            int word = (int) WORD.get(input, pos);
            int slot = word * 0x9e3779b1 >>> (32 - TABLE_BITS);
            int candidate = table[slot];
            table[slot] = pos;
            if (candidate < 0 || pos - candidate > MAX_OFFSET || (int) WORD.get(input, candidate) != word) {
                pos++;
                continue;
            }
            int end = pos + MIN_MATCH;
            int offset = pos - candidate;
            while (end + LAST_LITERALS < to && input[end] == input[end - offset]) end++;
            output.addSequence(input, literals, pos, offset, end - pos);
            pos = end;
            literals = end;
        }
        output.addLiterals(input, literals, to, 0);
        return new Packed(output.bytes, output.size);
    }

    private static final class Output {
        final byte[] bytes;
        int size;

        Output(int capacity) {
            bytes = new byte[capacity];
        }

        void addSequence(byte[] input, int from, int to, int offset, int matchLength) {
            int extra = matchLength - MIN_MATCH;
            addLiterals(input, from, to, Math.min(extra, 15));
            add(offset);
            add(offset >> 8);
            if (extra >= 15) addLength(extra - 15);
        }

        void addLiterals(byte[] input, int from, int to, int matchNibble) {
            int count = to - from;
            add(Math.min(count, 15) << 4 | matchNibble);
            if (count >= 15) addLength(count - 15);
            System.arraycopy(input, from, bytes, size, count);
            size += count;
        }

        private void addLength(int length) {
            int rest = length;
            for (; rest >= 255; rest -= 255) add(255);
            add(rest);
        }

        private void add(int value) {
            bytes[size++] = (byte) value;
        }
    }

    static byte[] decompress(Packed packed, int originalSize) {
        var input = new Input(packed.bytes);
        var original = new byte[originalSize];
        int size = 0;
        while (true) {
            int token = input.next();
            int literals = input.length(token >> 4);
            System.arraycopy(input.bytes, input.pos, original, size, literals);
            input.pos += literals;
            size += literals;
            if (input.pos == packed.size) return original;
            int offset = input.next() | input.next() << 8;
            int end = size + MIN_MATCH + input.length(token & 15);
            // Byte by byte, since a match may overlap what it writes.
            for (; size < end; size++) original[size] = original[size - offset];
        }
    }

    private static final class Input {
        final byte[] bytes;
        int pos;

        Input(byte[] bytes) {
            this.bytes = bytes;
        }

        int next() {
            return bytes[pos++] & 0xff;
        }

        /** A length that starts with four bits of the token. */
        int length(int nibble) {
            if (nibble < 15) return nibble;
            int length = nibble;
            int value;
            do {
                value = next();
                length += value;
            } while (value == 255);
            return length;
        }
    }
}
