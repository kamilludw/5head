import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.TreeSet;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int BRIEFS = 24;
static final int SEGMENTS_PER_CITY = 20;
static final int SEGMENTS = Pool.CITY_COUNT * SEGMENTS_PER_CITY;

/** What a package can be built from: a screen, its weekly price and the segments it reaches. */
record Offer(Screen screen, long costCents, int[] segments) {
    static Offer of(Screen screen, int city) {
        var rng = new Rng(screen.id());
        var segments = new TreeSet<Integer>();
        for (int n = 0; n < 12; n++) segments.add(city * SEGMENTS_PER_CITY + rng.below(SEGMENTS_PER_CITY));
        int visits = 24 + rng.below(24);
        for (int n = 0; n < visits; n++) {
            double u = rng.nextFloat();
            segments.add((int) (u * u * SEGMENTS));
        }
        long costCents = 1 + (long) screen.floorCents() * screen.weeklyImpressions() / 1000;
        return new Offer(screen, costCents, segments.stream().mapToInt(Integer::intValue).toArray());
    }

    long value(long[] segmentValues) {
        long value = 0;
        for (int segment : segments) value += segmentValues[segment];
        return value;
    }
}

/** @param segmentValues what reaching each segment is worth to this advertiser */
record Brief(long budgetCents, int maxPerCity, int category, String excludedVenue, long[] segmentValues) {
    static Brief draw(Rng rng, int[] people) {
        return new Brief(
                (5 + rng.below(60)) * 5_000L, 2 + rng.below(8), rng.below(24), Pool.VENUES.get(rng.below(16)),
                Arrays.stream(people).mapToLong(n -> (long) n * rng.below(4)).toArray());
    }

    boolean allows(Screen screen) {
        return (screen.blockedCategories() >>> category & 1) == 0 && !screen.venue().equals(excludedVenue);
    }
}

/** {@code value} was right when {@code round} screens had been chosen, and can only have fallen since. */
record Candidate(Offer offer, long value, int round) {
    boolean isBetterThan(Candidate other) {
        long left = value * other.offer.costCents();
        long right = other.value * offer.costCents();
        return left != right ? left > right : offer.screen().id() < other.offer.screen().id();
    }
}

/** A binary heap with the best candidate on top. */
static final class CandidateHeap {
    private final List<Candidate> items;

    /** Takes over the list. */
    CandidateHeap(List<Candidate> items) {
        this.items = items;
        for (int i = items.size() / 2 - 1; i >= 0; i--) siftDown(i);
    }

    boolean isEmpty() {
        return items.isEmpty();
    }

    void push(Candidate item) {
        int i = items.size();
        items.add(item);
        while (i > 0) {
            int parent = (i - 1) / 2;
            if (!item.isBetterThan(items.get(parent))) break;
            items.set(i, items.get(parent));
            i = parent;
        }
        items.set(i, item);
    }

    Candidate pop() {
        var last = items.removeLast();
        if (items.isEmpty()) return last;
        var top = items.set(0, last);
        siftDown(0);
        return top;
    }

    private void siftDown(int i) {
        var item = items.get(i);
        while (true) {
            int child = 2 * i + 1;
            if (child >= items.size()) break;
            if (child + 1 < items.size() && items.get(child + 1).isBetterThan(items.get(child))) child++;
            if (!items.get(child).isBetterThan(item)) break;
            items.set(i, items.get(child));
            i = child;
        }
        items.set(i, item);
    }
}

record ScreenPackage(List<Integer> screenIds, long costCents, long value, int segmentsCovered, int evaluations) {}

static List<Offer> makeOffers(List<Screen> pool) {
    var cities = new HashMap<String, Integer>();
    for (var screen : pool) cities.putIfAbsent(screen.city(), cities.size());
    return pool.stream().map(screen -> Offer.of(screen, cities.get(screen.city()))).toList();
}

/** Lazy greedy: the best value for money first, computed again only on top of the heap. */
static ScreenPackage buildPackage(Brief brief, List<Offer> offers) {
    long[] uncovered = brief.segmentValues().clone();
    var candidates = new ArrayList<Candidate>();
    for (var offer : offers) {
        if (brief.allows(offer.screen())) candidates.add(new Candidate(offer, offer.value(uncovered), 0));
    }
    var heap = new CandidateHeap(candidates);
    var chosenPerCity = new HashMap<String, Integer>();
    var screenIds = new ArrayList<Integer>();
    long costCents = 0;
    long value = 0;
    int segmentsCovered = 0;
    int evaluations = 0;

    while (!heap.isEmpty()) {
        var best = heap.pop();
        var offer = best.offer();
        String city = offer.screen().city();
        if (costCents + offer.costCents() > brief.budgetCents() || chosenPerCity.getOrDefault(city, 0) >= brief.maxPerCity()) continue;
        if (best.round() < screenIds.size()) {
            long fresh = offer.value(uncovered);
            evaluations++;
            if (fresh > 0) heap.push(new Candidate(offer, fresh, screenIds.size()));
            continue;
        }
        screenIds.add(offer.screen().id());
        costCents += offer.costCents();
        value += best.value();
        chosenPerCity.merge(city, 1, Integer::sum);
        for (int segment : offer.segments()) {
            if (uncovered[segment] > 0) segmentsCovered++;
            uncovered[segment] = 0;
        }
    }
    return new ScreenPackage(screenIds, costCents, value, segmentsCovered, evaluations);
}

void main(String[] args) {
    var offers = makeOffers(Pool.make(5_000, 3));
    var peopleRng = new Rng(3);
    int[] people = IntStream.range(0, SEGMENTS).map(_ -> 200 + peopleRng.below(5000)).toArray();

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < BRIEFS; n++) {
            var built = buildPackage(Brief.draw(rng, people), offers);
            built.screenIds().forEach(hash::add);
            hash.add((int) built.costCents());
            hash.add((int) built.value());
            hash.add(built.segmentsCovered());
            hash.add(built.evaluations());
        }
        return hash.value();
    });
}
