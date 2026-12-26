import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

final class Writer {
    private static final VarHandle FLOAT64 = MethodHandles.byteArrayViewVarHandle(double[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle INT32 = MethodHandles.byteArrayViewVarHandle(int[].class, ByteOrder.LITTLE_ENDIAN);

    private byte[] bytes = new byte[512];
    private int size;

    /** Only the first {@code size()} bytes are written. */
    byte[] bytes() {
        return bytes;
    }

    int size() {
        return size;
    }

    void integer(int field, long n) {
        if (n == 0) return;
        tag(field, Wire.VARINT);
        varint(n);
    }

    /** Zigzag. */
    void signed(int field, long n) {
        integer(field, n < 0 ? -2 * n - 1 : 2 * n);
    }

    void bool(int field, boolean value) {
        integer(field, value ? 1 : 0);
    }

    void float64(int field, double x) {
        if (x == 0) return;
        tag(field, Wire.FIXED64);
        int at = take(8);
        FLOAT64.set(bytes, at, x);
    }

    void fixed32(int field, int n) {
        if (n == 0) return;
        tag(field, Wire.FIXED32);
        int at = take(4);
        INT32.set(bytes, at, n);
    }

    void text(int field, String text) {
        if (!text.isEmpty()) textElement(field, text);
    }

    /** Written even if empty. */
    void textElement(int field, String text) {
        nested(field, text.getBytes(StandardCharsets.UTF_8));
    }

    void blob(int field, byte[] blob) {
        if (blob.length > 0) nested(field, blob);
    }

    private void nested(int field, byte[] content) {
        int start = open(field);
        int at = take(content.length);
        System.arraycopy(content, 0, bytes, at, content.length);
        close(start);
    }

    void packed(int field, long[] numbers) {
        if (numbers.length == 0) return;
        int start = open(field);
        for (long n : numbers) varint(n);
        close(start);
    }

    /** Starts something nested; returns where its content starts, for {@code close}. */
    int open(int field) {
        tag(field, Wire.BYTES);
        take(1);
        return size;
    }

    /** Puts the length in front, for which {@code open} has kept one byte free. */
    void close(int start) {
        int length = size - start;
        int extra = 0;
        while (length >> 7 * extra > 127) extra++;
        if (extra > 0) {
            take(extra);
            System.arraycopy(bytes, start, bytes, start + extra, length);
        }
        int at = start - 1;
        for (; length > 127; length >>= 7) bytes[at++] = (byte) (length | 128);
        bytes[at] = (byte) length;
    }

    private void tag(int field, int wire) {
        varint(field << 3 | wire);
    }

    private void varint(long number) {
        long n = number;
        for (; n > 127; n >>= 7) add((byte) (n | 128));
        add((byte) n);
    }

    private void add(byte value) {
        int at = take(1);
        bytes[at] = value;
    }

    /** Makes room for the next bytes and returns where they go. {@code bytes} may be another array afterwards. */
    private int take(int count) {
        if (size + count > bytes.length) bytes = Arrays.copyOf(bytes, Math.max(2 * bytes.length, size + count));
        size += count;
        return size - count;
    }
}
