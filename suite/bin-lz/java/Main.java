import java.util.Arrays;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int LOG_SIZE = 5_242_880;
static final int TEXT_SIZE = 4_194_304;
static final int BLOCK_SIZE = 262_144;

void main(String[] args) {
    var log = Log.make(LOG_SIZE);

    Bench.run(args, i -> {
        int start = new Rng(i).below(LOG_SIZE - TEXT_SIZE + 1);
        var hash = new Hash();
        for (int from = start; from < start + TEXT_SIZE; from += BLOCK_SIZE) {
            int to = from + BLOCK_SIZE;
            var packed = Lz.compress(log, from, to);
            var original = Lz.decompress(packed, BLOCK_SIZE);
            if (!Arrays.equals(original, 0, BLOCK_SIZE, log, from, to)) throw new IllegalStateException("the block at " + from + " did not survive");
            if (i % 8 == 7) hash.addBytes(Arrays.copyOf(packed.bytes(), packed.size()));
            else hash.add(packed.size());
        }
        return hash.value();
    });
}
