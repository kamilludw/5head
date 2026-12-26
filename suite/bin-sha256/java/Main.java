import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int DIGESTS = 2000;
static final int[] LENGTH_LIMITS = {64, 512, 4096, 16_384};

/** Part of a larger array. */
record Slice(byte[] bytes, int from, int size) {
    static Slice draw(Rng rng, byte[] data, int size) {
        return new Slice(data, rng.below(data.length - size), size);
    }
}

static byte[] makeData() {
    var rng = new Rng(1);
    var data = new byte[1_048_576];
    for (int n = 0; n < data.length; n++) data[n] = (byte) (rng.next() >>> 24);
    return data;
}

static byte[] sha256(Slice message) {
    return new Sha256().update(message.bytes, message.from, message.size).digest();
}

static byte[] hmacSha256(Slice key, Slice message) {
    var keyBlock = new byte[Sha256.BLOCK_SIZE];
    if (key.size > Sha256.BLOCK_SIZE) System.arraycopy(sha256(key), 0, keyBlock, 0, Sha256.DIGEST_SIZE);
    else System.arraycopy(key.bytes, key.from, keyBlock, 0, key.size);

    var inner = new Sha256().update(xor(keyBlock, 0x36)).update(message.bytes, message.from, message.size).digest();
    return new Sha256().update(xor(keyBlock, 0x5c)).update(inner).digest();
}

static byte[] xor(byte[] block, int pad) {
    var padded = new byte[block.length];
    for (int n = 0; n < block.length; n++) padded[n] = (byte) (block[n] ^ pad);
    return padded;
}

void main(String[] args) {
    var data = makeData();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < DIGESTS; n++) {
            int size = rng.below(LENGTH_LIMITS[rng.below(LENGTH_LIMITS.length)]);
            var message = Slice.draw(rng, data, size);
            boolean isSigned = rng.below(2) == 1;
            hash.addBytes(isSigned ? hmacSha256(Slice.draw(rng, data, 1 + rng.below(100)), message) : sha256(message));
        }
        return hash.value();
    });
}
