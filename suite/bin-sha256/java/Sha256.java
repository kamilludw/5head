import java.util.Arrays;

/** Takes a message in pieces and gives its digest, once. */
final class Sha256 {
    static final int BLOCK_SIZE = 64;
    static final int DIGEST_SIZE = 32;

    private static final int[] ROUND_CONSTANTS = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    };

    private final int[] state = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    private final int[] schedule = new int[64];
    /** The bytes that did not fill a block yet. */
    private final byte[] rest = new byte[BLOCK_SIZE];
    private int used;
    private long length;

    Sha256 update(byte[] bytes) {
        return update(bytes, 0, bytes.length);
    }

    Sha256 update(byte[] bytes, int from, int size) {
        length += size;
        int at = from;
        int end = from + size;
        if (used > 0) {
            int head = Math.min(size, BLOCK_SIZE - used);
            System.arraycopy(bytes, at, rest, used, head);
            at += head;
            used += head;
            if (used < BLOCK_SIZE) return this;
            compress(rest, 0);
        }
        for (; at + BLOCK_SIZE <= end; at += BLOCK_SIZE) compress(bytes, at);
        used = end - at;
        System.arraycopy(bytes, at, rest, 0, used);
        return this;
    }

    byte[] digest() {
        rest[used++] = (byte) 0x80;
        Arrays.fill(rest, used, BLOCK_SIZE, (byte) 0);
        if (used > BLOCK_SIZE - 8) {
            compress(rest, 0);
            Arrays.fill(rest, (byte) 0);
        }
        long bitLength = length * 8;
        writeWord(rest, BLOCK_SIZE - 8, (int) (bitLength >>> 32));
        writeWord(rest, BLOCK_SIZE - 4, (int) bitLength);
        compress(rest, 0);

        var digest = new byte[DIGEST_SIZE];
        for (int n = 0; n < state.length; n++) writeWord(digest, 4 * n, state[n]);
        return digest;
    }

    /** The block starts at {@code from}. */
    private void compress(byte[] bytes, int from) {
        var w = schedule;
        for (int t = 0; t < 16; t++) w[t] = readWord(bytes, from + 4 * t);
        for (int t = 16; t < w.length; t++) {
            int early = w[t - 15];
            int late = w[t - 2];
            int s0 = Integer.rotateRight(early, 7) ^ Integer.rotateRight(early, 18) ^ (early >>> 3);
            int s1 = Integer.rotateRight(late, 17) ^ Integer.rotateRight(late, 19) ^ (late >>> 10);
            w[t] = w[t - 16] + s0 + w[t - 7] + s1;
        }

        int a = state[0];
        int b = state[1];
        int c = state[2];
        int d = state[3];
        int e = state[4];
        int f = state[5];
        int g = state[6];
        int h = state[7];
        for (int t = 0; t < w.length; t++) {
            int s1 = Integer.rotateRight(e, 6) ^ Integer.rotateRight(e, 11) ^ Integer.rotateRight(e, 25);
            int choice = (e & f) ^ (~e & g);
            int t1 = h + s1 + choice + ROUND_CONSTANTS[t] + w[t];
            int s0 = Integer.rotateRight(a, 2) ^ Integer.rotateRight(a, 13) ^ Integer.rotateRight(a, 22);
            int majority = (a & b) ^ (a & c) ^ (b & c);
            h = g;
            g = f;
            f = e;
            e = d + t1;
            d = c;
            c = b;
            b = a;
            a = t1 + s0 + majority;
        }
        state[0] += a;
        state[1] += b;
        state[2] += c;
        state[3] += d;
        state[4] += e;
        state[5] += f;
        state[6] += g;
        state[7] += h;
    }

    private static int readWord(byte[] bytes, int at) {
        return (bytes[at] & 0xff) << 24 | (bytes[at + 1] & 0xff) << 16 | (bytes[at + 2] & 0xff) << 8 | bytes[at + 3] & 0xff;
    }

    private static void writeWord(byte[] bytes, int at, int word) {
        bytes[at] = (byte) (word >>> 24);
        bytes[at + 1] = (byte) (word >>> 16);
        bytes[at + 2] = (byte) (word >>> 8);
        bytes[at + 3] = (byte) word;
    }
}
