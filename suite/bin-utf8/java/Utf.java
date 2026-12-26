final class Utf {
    static final int REPLACEMENT = 0xfffd;

    private Utf() {}

    /** The first {@code count} code points count. */
    record Decoded(int[] codePoints, int count, int replacements) {}

    /** The first {@code size} bytes count. */
    record Encoded(byte[] bytes, int size) {}

    /** Decodes the bytes from {@code from} to {@code to}, with one U+FFFD for every maximal subpart of a bad sequence. */
    static Decoded decodeUtf8(byte[] bytes, int from, int to) {
        var codePoints = new int[to - from];
        int count = 0;
        int replacements = 0;
        int at = from;
        while (at < to) {
            int lead = bytes[at++] & 0xff;
            if (lead < 0x80) {
                codePoints[count++] = lead;
                continue;
            }
            int missing;
            int codePoint;
            // What the next byte may be.
            int low = 0x80;
            int high = 0xbf;
            if (lead >= 0xc2 && lead <= 0xdf) {
                missing = 1;
                codePoint = lead & 0x1f;
            } else if (lead >= 0xe0 && lead <= 0xef) {
                missing = 2;
                codePoint = lead & 0x0f;
                if (lead == 0xe0) low = 0xa0;
                if (lead == 0xed) high = 0x9f;
            } else if (lead >= 0xf0 && lead <= 0xf4) {
                missing = 3;
                codePoint = lead & 0x07;
                if (lead == 0xf0) low = 0x90;
                if (lead == 0xf4) high = 0x8f;
            } else {
                codePoints[count++] = REPLACEMENT;
                replacements++;
                continue;
            }
            for (; missing > 0 && at < to; missing--) {
                int next = bytes[at] & 0xff;
                if (next < low || next > high) break;
                codePoint = codePoint << 6 | next & 0x3f;
                at++;
                low = 0x80;
                high = 0xbf;
            }
            if (missing > 0) {
                codePoint = REPLACEMENT;
                replacements++;
            }
            codePoints[count++] = codePoint;
        }
        return new Decoded(codePoints, count, replacements);
    }

    /** Returns where the next code point goes. */
    static int writeUtf8(byte[] target, int from, int codePoint) {
        int at = from;
        if (codePoint < 0x80) {
            target[at++] = (byte) codePoint;
        } else if (codePoint < 0x800) {
            target[at++] = (byte) (0xc0 | codePoint >> 6);
            target[at++] = continuation(codePoint);
        } else if (codePoint < 0x10000) {
            target[at++] = (byte) (0xe0 | codePoint >> 12);
            target[at++] = continuation(codePoint >> 6);
            target[at++] = continuation(codePoint);
        } else {
            target[at++] = (byte) (0xf0 | codePoint >> 18);
            target[at++] = continuation(codePoint >> 12);
            target[at++] = continuation(codePoint >> 6);
            target[at++] = continuation(codePoint);
        }
        return at;
    }

    private static byte continuation(int bits) {
        return (byte) (0x80 | bits & 0x3f);
    }

    /** Little-endian. */
    static Encoded encodeUtf16(Decoded decoded) {
        var utf16 = new byte[decoded.count * 4];
        int size = 0;
        for (int n = 0; n < decoded.count; n++) {
            int codePoint = decoded.codePoints[n];
            if (codePoint < 0x10000) {
                size = writeUnit(utf16, size, codePoint);
                continue;
            }
            int offset = codePoint - 0x10000;
            size = writeUnit(utf16, size, 0xd800 | offset >> 10);
            size = writeUnit(utf16, size, 0xdc00 | offset & 0x3ff);
        }
        return new Encoded(utf16, size);
    }

    private static int writeUnit(byte[] target, int at, int unit) {
        target[at] = (byte) unit;
        target[at + 1] = (byte) (unit >> 8);
        return at + 2;
    }

    /** For well-formed little-endian UTF-16. */
    static Encoded utf16ToUtf8(Encoded utf16) {
        var utf8 = new byte[utf16.size / 2 * 3];
        int size = 0;
        for (int at = 0; at < utf16.size; at += 2) {
            int codePoint = readUnit(utf16.bytes, at);
            if (codePoint >= 0xd800 && codePoint <= 0xdbff) {
                at += 2;
                codePoint = 0x10000 + ((codePoint & 0x3ff) << 10) + (readUnit(utf16.bytes, at) & 0x3ff);
            }
            size = writeUtf8(utf8, size, codePoint);
        }
        return new Encoded(utf8, size);
    }

    private static int readUnit(byte[] utf16, int at) {
        return utf16[at] & 0xff | (utf16[at + 1] & 0xff) << 8;
    }
}
