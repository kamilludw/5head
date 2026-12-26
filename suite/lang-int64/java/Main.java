import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import lib.Bench;
import lib.Hash;

static final int BUFFER_BYTES = 524_288;
static final int BLOCKS = 8000;
static final int BLOCK_BYTES = 256;
static final int KEYS = 160_000;
static final int BUCKETS = 64;
static final int IDS = 500_000;
static final int NODES = 4;
static final long CLOCK_START = 1_700_000_000_000L;
static final long[] CLOCK_STEPS = {-2, 1, 2, 3};

static final class SplitMix64 {
    private long state;

    SplitMix64(long state) {
        this.state = state;
    }

    long next() {
        state += 0x9e3779b97f4a7c15L;
        long z = state;
        z = (z ^ z >>> 30) * 0xbf58476d1ce4e5b9L;
        z = (z ^ z >>> 27) * 0x94d049bb133111ebL;
        return z ^ z >>> 31;
    }
}

static final class Hashes {
    static final long FNV_PRIME = 0x100000001b3L;
    private static final long FNV_OFFSET = 0xcbf29ce484222325L;

    private static final long PRIME_1 = 0x9e3779b185ebca87L;
    private static final long PRIME_2 = 0xc2b2ae3d27d4eb4fL;
    private static final long PRIME_3 = 0x165667b19e3779f9L;
    private static final long PRIME_4 = 0x85ebca77c2b2ae63L;
    private static final long PRIME_5 = 0x27d4eb2f165667c5L;

    private Hashes() {}

    static long fnv1a(ByteBuffer buffer, int start, int length) {
        long hash = FNV_OFFSET;
        for (int at = start; at < start + length; at++) hash = (hash ^ Byte.toUnsignedLong(buffer.get(at))) * FNV_PRIME;
        return hash;
    }

    /** The buffer must be little-endian. */
    static long xxHash64(ByteBuffer buffer, int start, int length, long seed) {
        int at = start;
        int end = start + length;
        long hash = seed + PRIME_5;
        if (length >= 32) {
            long a = seed + PRIME_1 + PRIME_2;
            long b = seed + PRIME_2;
            long c = seed;
            long d = seed - PRIME_1;
            for (; at <= end - 32; at += 32) {
                a = mixLane(a, buffer.getLong(at));
                b = mixLane(b, buffer.getLong(at + 8));
                c = mixLane(c, buffer.getLong(at + 16));
                d = mixLane(d, buffer.getLong(at + 24));
            }
            hash = Long.rotateLeft(a, 1) + Long.rotateLeft(b, 7) + Long.rotateLeft(c, 12) + Long.rotateLeft(d, 18);
            hash = mergeLane(mergeLane(mergeLane(mergeLane(hash, a), b), c), d);
        }
        hash += length;

        for (; at <= end - 8; at += 8) {
            hash ^= mixLane(0, buffer.getLong(at));
            hash = Long.rotateLeft(hash, 27) * PRIME_1 + PRIME_4;
        }
        if (at <= end - 4) {
            hash ^= Integer.toUnsignedLong(buffer.getInt(at)) * PRIME_1;
            hash = Long.rotateLeft(hash, 23) * PRIME_2 + PRIME_3;
            at += 4;
        }
        for (; at < end; at++) {
            hash ^= Byte.toUnsignedLong(buffer.get(at)) * PRIME_5;
            hash = Long.rotateLeft(hash, 11) * PRIME_1;
        }

        hash = (hash ^ hash >>> 33) * PRIME_2;
        hash = (hash ^ hash >>> 29) * PRIME_3;
        return hash ^ hash >>> 32;
    }

    private static long mixLane(long lane, long word) {
        return Long.rotateLeft(lane + word * PRIME_2, 31) * PRIME_1;
    }

    private static long mergeLane(long hash, long lane) {
        return (hash ^ mixLane(0, lane)) * PRIME_1 + PRIME_4;
    }
}

/** Makes ids that grow with time, and never repeat for a node even if the clock goes back. */
static final class IdMaker {
    private static final int TIME_SHIFT = 22;
    private static final int NODE_SHIFT = 12;
    private static final long NODE_MASK = 1023;
    private static final long SEQUENCE_MASK = 4095;

    private final long node;
    private long time;
    private long sequence;

    IdMaker(long node) {
        this.node = node;
    }

    long next(long clock) {
        if (clock > time) {
            time = clock;
            sequence = 0;
        } else if (sequence < SEQUENCE_MASK) {
            sequence++;
        } else {
            time++;
            sequence = 0;
        }
        return time << TIME_SHIFT | node << NODE_SHIFT | sequence;
    }

    static int nodeOf(long id) {
        return (int) (id >>> NODE_SHIFT & NODE_MASK);
    }

    static int sequenceOf(long id) {
        return (int) (id & SEQUENCE_MASK);
    }
}

static int drawStart(long word) {
    return (int) ((word >>> 32) % (BUFFER_BYTES - BLOCK_BYTES));
}

static void add64(Hash hash, long x) {
    hash.add((int) (x >>> 32));
    hash.add((int) x);
}

static void hashBlocks(Hash hash, SplitMix64 random, ByteBuffer buffer) {
    long digest = 0;
    for (int n = 0; n < BLOCKS; n++) {
        long word = random.next();
        int length = (int) Long.remainderUnsigned(word, BLOCK_BYTES);
        digest = Hashes.xxHash64(buffer, drawStart(word), length, digest);
        add64(hash, digest);
    }
}

static void countKeys(Hash hash, SplitMix64 random, ByteBuffer buffer) {
    var buckets = new int[BUCKETS];
    long sum = 0;
    for (int n = 0; n < KEYS; n++) {
        long word = random.next();
        int length = 8 + (int) Long.remainderUnsigned(word, 24);
        long key = Hashes.fnv1a(buffer, drawStart(word), length);
        buckets[(int) (key >>> 58)]++;
        sum += key;
    }
    for (int count : buckets) hash.add(count);
    add64(hash, sum);
}

static void makeIds(Hash hash, SplitMix64 random) {
    var makers = new IdMaker[NODES];
    Arrays.setAll(makers, IdMaker::new);
    long clock = CLOCK_START;
    var ids = new long[IDS];
    for (int n = 0; n < IDS; n++) {
        long word = random.next();
        if (word >>> 51 == 0) clock += CLOCK_STEPS[(int) (word >>> 2 & 3)];
        ids[n] = makers[(int) (word & 3)].next(clock);
    }
    // The top bit of an id stays 0 until the year 2039, so signed order will do.
    Arrays.sort(ids);

    var milliseconds = new int[NODES];
    var highest = new int[NODES];
    long fold = 0;
    for (long id : ids) {
        fold = (fold ^ id) * Hashes.FNV_PRIME;
        int node = IdMaker.nodeOf(id);
        int sequence = IdMaker.sequenceOf(id);
        if (sequence == 0) milliseconds[node]++;
        highest[node] = Math.max(highest[node], sequence);
    }
    add64(hash, fold);
    for (int node = 0; node < NODES; node++) {
        hash.add(milliseconds[node]);
        hash.add(highest[node]);
    }
}

void main(String[] args) {
    Bench.run(args, i -> {
        var random = new SplitMix64(i);
        var buffer = ByteBuffer.allocate(BUFFER_BYTES).order(ByteOrder.LITTLE_ENDIAN);
        while (buffer.hasRemaining()) buffer.putLong(random.next());

        var hash = new Hash();
        hashBlocks(hash, random, buffer);
        countKeys(hash, random, buffer);
        makeIds(hash, random);
        return hash.value();
    });
}
