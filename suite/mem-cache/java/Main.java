import java.util.LinkedHashMap;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

record Profile(int[] segments, int bidCents, int seenAt) {
    static Profile draw(Rng rng, int now) {
        var segments = new int[rng.below(4) + 2];
        for (int s = 0; s < segments.length; s++) segments[s] = rng.below(5000);
        return new Profile(segments, rng.below(2000), now);
    }

    void addTo(Hash hash) {
        hash.add(bidCents);
        hash.add(seenAt);
        for (int segment : segments) hash.add(segment);
    }
}

static final class Cache {
    private record Entry(Profile value, int expiresAt) {}

    private final int capacity;
    /** In order of last use, the oldest first. */
    private final LinkedHashMap<Integer, Entry> entries = new LinkedHashMap<>(16, 0.75f, true);
    private int hits;
    private int misses;
    private int expired;
    private int evicted;

    Cache(int capacity) {
        this.capacity = capacity;
    }

    /** Returns null on a miss. */
    Profile get(int key, int now) {
        var entry = entries.get(key);
        if (entry == null) {
            misses++;
            return null;
        }
        if (entry.expiresAt <= now) {
            entries.remove(key);
            expired++;
            misses++;
            return null;
        }
        hits++;
        return entry.value;
    }

    void put(int key, Profile value, int expiresAt) {
        entries.put(key, new Entry(value, expiresAt));
        if (entries.size() > capacity) {
            entries.pollFirstEntry();
            evicted++;
        }
    }

    void delete(int key) {
        entries.remove(key);
    }

    /** Removes what has expired among the {@code limit} oldest entries. */
    void sweep(int now, int limit) {
        var oldestFirst = entries.values().iterator();
        for (int n = 0; n < limit && oldestFirst.hasNext(); n++) {
            if (oldestFirst.next().expiresAt > now) continue;
            oldestFirst.remove();
            expired++;
        }
    }

    int[] stats() {
        return new int[] {entries.size(), hits, misses, expired, evicted};
    }

    IntStream newestKeys(int limit) {
        return entries.sequencedKeySet().reversed().stream().limit(limit).mapToInt(Integer::intValue);
    }
}

final Cache cache = new Cache(400_000);
int now = 0;

static int drawKey(Rng rng) {
    double u = rng.nextFloat();
    return (int) (u * u * 1_000_000);
}

void putNew(Rng rng, int key) {
    var profile = Profile.draw(rng, now);
    cache.put(key, profile, now + 50_000 + rng.below(1_000_000));
}

void operate(Rng rng, Hash hash) {
    int key = drawKey(rng);
    int action = rng.below(20);
    if (action == 19) {
        cache.delete(key);
        return;
    }
    var profile = action < 14 ? cache.get(key, now) : null;
    if (profile == null) putNew(rng, key);
    else profile.addTo(hash);
}

void main(String[] args) {
    var setup = new Rng(1);
    for (int n = 0; n < 600_000; n++) {
        now++;
        putNew(setup, drawKey(setup));
    }

    Bench.run(args, i -> {
        var rng = new Rng(i + 100);
        var hash = new Hash();
        for (int n = 1; n <= 100_000; n++) {
            now++;
            operate(rng, hash);
            if (n % 10_000 == 0) cache.sweep(now, 5000);
        }
        for (int n : cache.stats()) hash.add(n);
        cache.newestKeys(1000).forEach(hash::add);
        return hash.value();
    });
}
