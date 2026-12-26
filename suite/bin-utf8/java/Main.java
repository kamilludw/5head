import java.util.Arrays;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int SOURCE_SIZE = 12_000_000;
static final int WINDOW_SIZE = 4_000_000;
static final int CLASS_COUNT = 11;

static int[] countClasses(Utf.Decoded decoded) {
    var counts = new int[CLASS_COUNT];
    for (int n = 0; n < decoded.count(); n++) counts[classOf(decoded.codePoints()[n])]++;
    return counts;
}

static int classOf(int codePoint) {
    if (codePoint == ' ') return 0;
    if (codePoint >= '0' && codePoint <= '9') return 1;
    if (codePoint >= 'A' && codePoint <= 'Z') return 2;
    if (codePoint >= 'a' && codePoint <= 'z') return 3;
    if (codePoint < 0x80) return 4;
    if (codePoint < 0x100) return 5;
    if (codePoint < 0x800) return 6;
    if (codePoint == Utf.REPLACEMENT) return 7;
    if (codePoint >= 0xe000 && codePoint <= 0xf8ff) return 8;
    return codePoint < 0x10000 ? 9 : 10;
}

void main(String[] args) {
    var source = Source.make(new Rng(1), SOURCE_SIZE);

    Bench.run(args, i -> {
        int start = new Rng(i).below(SOURCE_SIZE - WINDOW_SIZE + 1);
        var decoded = Utf.decodeUtf8(source, start, start + WINDOW_SIZE);
        var counts = countClasses(decoded);
        var utf16 = Utf.encodeUtf16(decoded);
        var utf8 = Utf.utf16ToUtf8(utf16);

        var hash = new Hash();
        hash.add(decoded.replacements());
        for (int count : counts) hash.add(count);
        hash.add(utf16.size());
        if (i % 8 == 7) hash.addBytes(Arrays.copyOf(utf8.bytes(), utf8.size()));
        else hash.add(utf8.size());
        return hash.value();
    });
}
