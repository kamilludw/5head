final class Checksums {
    private static final int[] CRC_TABLE = makeCrcTable();

    private Checksums() {}

    /** @param lineLength must stay below 3800, or the sums outgrow 31 bits before they are reduced */
    static int adler32(byte[] bytes, int lineLength) {
        int a = 1;
        int b = 0;
        for (int line = 0; line < bytes.length; line += lineLength) {
            for (int i = line; i < line + lineLength; i++) {
                a += bytes[i] & 0xff;
                b += a;
            }
            a %= 65_521;
            b %= 65_521;
        }
        return b << 16 | a;
    }

    static int crc32(byte[] bytes) {
        int crc = -1;
        for (byte value : bytes) crc = CRC_TABLE[(crc ^ value) & 0xff] ^ crc >>> 8;
        return ~crc;
    }

    private static int[] makeCrcTable() {
        var table = new int[256];
        for (int n = 0; n < table.length; n++) {
            int c = n;
            for (int bit = 0; bit < 8; bit++) c = (c & 1) == 1 ? 0xedb88320 ^ c >>> 1 : c >>> 1;
            table[n] = c;
        }
        return table;
    }
}
