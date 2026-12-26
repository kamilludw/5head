import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

final class Reader {
    private static final VarHandle FLOAT64 = MethodHandles.byteArrayViewVarHandle(double[].class, ByteOrder.LITTLE_ENDIAN);
    private static final int MAX_VARINT_SIZE = 8;
    private static final long MAX_INT = (1L << 53) - 1;

    private final byte[] bytes;
    private final int end;
    private final CharsetDecoder utf8;
    private int pos;

    Reader(byte[] bytes, int size) {
        this(bytes, 0, size, StandardCharsets.UTF_8.newDecoder());
    }

    private Reader(byte[] bytes, int from, int end, CharsetDecoder utf8) {
        this.bytes = bytes;
        this.pos = from;
        this.end = end;
        this.utf8 = utf8;
    }

    /** The field and wire type of the next value as {@code field << 3 | wire}, or 0 at the end. */
    int nextTag() throws DecodeException {
        if (pos == end) return 0;
        long tag = varint();
        if (tag < 8) throw new DecodeException(DecodeException.Fault.TAG);
        // No message has a field that high, so it is enough to know how to skip it.
        return tag > Integer.MAX_VALUE ? Integer.MIN_VALUE | (int) (tag & 7) : (int) tag;
    }

    long varint() throws DecodeException {
        long value = 0;
        for (int n = 0; n < MAX_VARINT_SIZE; n++) {
            byte next = bytes[take(1)];
            value |= (long) (next & 127) << 7 * n;
            if (next < 0) continue;
            if (value > MAX_INT) break;
            return value;
        }
        throw new DecodeException(DecodeException.Fault.VARINT);
    }

    /** Zigzag. */
    long signed() throws DecodeException {
        long n = varint();
        return n >> 1 ^ -(n & 1);
    }

    boolean bool() throws DecodeException {
        return varint() != 0;
    }

    double float64() throws DecodeException {
        double x = (double) FLOAT64.get(bytes, take(8));
        if (!Double.isFinite(x)) throw new DecodeException(DecodeException.Fault.DOUBLE);
        return x;
    }

    Reader nested() throws DecodeException {
        int from = take(varint());
        return new Reader(bytes, from, pos, utf8);
    }

    byte[] blob() throws DecodeException {
        int from = take(varint());
        return Arrays.copyOfRange(bytes, from, pos);
    }

    String text() throws DecodeException {
        int from = take(varint());
        try {
            return utf8.decode(ByteBuffer.wrap(bytes, from, pos - from)).toString();
        } catch (CharacterCodingException e) {
            throw new DecodeException(DecodeException.Fault.TEXT);
        }
    }

    /** Returns the numbers with those of a packed list behind them. */
    long[] packed(long[] numbers) throws DecodeException {
        var list = nested();
        int size = numbers.length;
        // Every number takes at least a byte.
        var all = Arrays.copyOf(numbers, size + list.end - list.pos);
        while (list.pos < list.end) all[size++] = list.varint();
        return Arrays.copyOf(all, size);
    }

    void skip(int tag) throws DecodeException {
        switch (tag & 7) {
            case Wire.VARINT -> varint();
            case Wire.FIXED64 -> take(8);
            case Wire.BYTES -> take(varint());
            case Wire.FIXED32 -> take(4);
            default -> throw new DecodeException(DecodeException.Fault.TAG);
        }
    }

    /** Goes past the next bytes and returns where they start. */
    private int take(long size) throws DecodeException {
        if (size > end - pos) throw new DecodeException(DecodeException.Fault.TRUNCATED);
        pos += (int) size;
        return pos - (int) size;
    }
}
