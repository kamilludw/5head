import java.util.Arrays;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int BLOCKS = 48;
static final int MIN_BLOCK = 32_768;
static final int BLOCK_SPREAD = 65_537;

void main(String[] args) {
    var sources = Sources.make();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < BLOCKS; n++) {
            var source = sources.get(rng.below(sources.size()));
            int size = MIN_BLOCK + rng.below(BLOCK_SPREAD);
            int from = rng.below(Sources.SIZE - size);
            var packed = Huffman.encode(source, from, from + size);
            var original = Huffman.decode(packed, size);
            if (!Arrays.equals(original, 0, size, source, from, from + size)) throw new IllegalStateException("block " + n + " did not survive");
            hash.addBytes(Arrays.copyOf(packed, Huffman.HEADER_SIZE));
            if (i % 8 == 7) hash.addBytes(packed);
            else hash.add(packed.length);
        }
        return hash.value();
    });
}
