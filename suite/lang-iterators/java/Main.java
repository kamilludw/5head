import java.util.Iterator;
import java.util.function.BiFunction;
import java.util.stream.Gatherer;
import java.util.stream.Gatherers;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int QUERIES = 400;
static final int AUDIENCE = 4000;
static final int SCREENS = 250;
static final int FAR = 1_000_000;

record Offer(int time, int bid) {}

/** The one stage that streams lack. Ends with the shorter side. */
static <A, B, R> Gatherer<A, ?, R> zipWith(Iterator<B> others, BiFunction<A, B, R> combine) {
    return Gatherer.ofSequential((_, item, downstream) -> others.hasNext() && downstream.push(combine.apply(item, others.next())));
}

/** {@code Stream.reduce} wants an associative function, which {@code total * 31 + n} is not. */
static int roll(Stream<Integer> numbers) {
    return numbers.gather(Gatherers.fold(() -> 0, (total, n) -> total * 31 + n)).findFirst().orElseThrow();
}

/** A scrambled number, unsigned. */
static int mix(int seed, int n) {
    int h = (n ^ seed) * 0x9e3779b1;
    return h ^ h >>> 15;
}

/** From 0 to {@code limit}, exclusive. */
static int mixBelow(int limit, int seed, int n) {
    return Integer.remainderUnsigned(mix(seed, n), limit);
}

static int audienceBlocks(int seed, int first, int size) {
    return roll(IntStream.range(first, first + AUDIENCE)
            .map(n -> mix(seed, n))
            .filter(h -> Integer.remainderUnsigned(h, 10) < 7)
            .mapToObj(h -> Integer.remainderUnsigned(h, 1000))
            .gather(Gatherers.windowFixed(size))
            .map(block -> block.stream().mapToInt(Integer::intValue).sum()));
}

static int openHours(int seed) {
    return IntStream.range(0, SCREENS)
            .flatMap(screen -> IntStream.range(5 + screen % 4, 20 + screen % 5).map(hour -> mixBelow(500, seed, screen * 24 + hour)))
            .filter(audience -> audience >= 50)
            .sum();
}

static int bidsInWindow(int seed, int first, int end) {
    var times = IntStream.range(0, FAR).map(n -> n * 50 + mixBelow(50, seed, n)).takeWhile(time -> time < end);
    var bids = IntStream.range(first, first + FAR).map(n -> 100 + mixBelow(900, seed, n));
    return roll(times.boxed()
            .gather(zipWith(bids.iterator(), Offer::new))
            .filter(offer -> (offer.time + offer.bid) % 3 != 0)
            .map(offer -> offer.time ^ offer.bid));
}

void main(String[] args) {
    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int q = 0; q < QUERIES; q++) {
            int seed = rng.next();
            int first = rng.below(1_000_000);
            int size = 8 + rng.below(17);
            int end = 50_000 + rng.below(100_000);
            hash.add(audienceBlocks(seed, first, size));
            hash.add(openHours(seed));
            hash.add(bidsInWindow(seed, first, end));
        }
        return hash.value();
    });
}
