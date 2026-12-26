import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;

static final int DAYS = 28;
static final int AUCTIONS_PER_DAY = 10_000;
static final int LEVELS = 4;

/**
 * @param highest 0 if nobody bid
 * @param second 0 if fewer than two bid
 */
record Auction(String country, String venue, int block, int floorCents, int highest, int second) {
    /** Its segments, from fine to coarse. */
    List<String> keys() {
        return List.of(country + "|" + venue + "|" + block, country + "|" + venue, country, "all");
    }
}

record Floor(int auctions, int cents, double expected) {}

// --- Learning

record Segment(List<Integer> highest, List<Integer> second) {
    Segment() {
        this(new ArrayList<>(), new ArrayList<>());
    }

    void add(Auction auction) {
        highest.add(auction.highest());
        second.add(auction.second());
    }

    /** The floor that would have earned the most. */
    Floor bestFloor() {
        highest.sort(Comparator.reverseOrder());
        second.sort(Comparator.reverseOrder());
        long best = 0;
        int cents = 0;
        int paidSecond = 0;
        long secondSum = 0;
        for (int n = 0; n < highest.size(); n++) {
            int floor = highest.get(n);
            while (paidSecond < second.size() && second.get(paidSecond) >= floor) secondSum += second.get(paidSecond++);
            // Among equal bids only the last counts every sale; those before it come out lower and do no harm.
            long revenue = secondSum + (long) floor * (n + 1 - paidSecond);
            if (revenue >= best) {
                best = revenue;
                cents = floor;
            }
        }
        return new Floor(highest.size(), cents, (double) best / highest.size());
    }
}

static Map<String, Segment> groupBySegment(List<List<Auction>> days) {
    var segments = new HashMap<String, Segment>();
    for (var auctions : days) {
        for (var auction : auctions) {
            if (auction.highest() == 0) continue;
            for (var key : auction.keys()) segments.computeIfAbsent(key, _ -> new Segment()).add(auction);
        }
    }
    return segments;
}

static Map<String, Floor> learn(Map<String, Segment> segments, int least) {
    var floors = new HashMap<String, Floor>();
    segments.forEach((key, segment) -> {
        if (segment.highest().size() >= least) floors.put(key, segment.bestFloor());
    });
    return floors;
}

// --- Replaying

static final class Takings {
    int sold;
    int cents;

    void sell(Auction auction, int floorCents) {
        if (auction.highest() < floorCents) return;
        sold++;
        cents += Math.max(auction.second(), floorCents);
    }
}

/** What one country would have earned in a day. */
static final class Replay {
    private final Takings learnt = new Takings();
    private final Takings old = new Takings();
    /** How many auctions got their floor from the n-th of their segments. */
    private final int[] levels = new int[LEVELS];
    private int auctions;

    void add(Auction auction, Map<String, Floor> floors) {
        auctions++;
        learnt.sell(auction, findFloor(auction, floors));
        old.sell(auction, auction.floorCents());
    }

    private int findFloor(Auction auction, Map<String, Floor> floors) {
        var keys = auction.keys();
        for (int level = 0; level < LEVELS; level++) {
            var floor = floors.get(keys.get(level));
            if (floor == null) continue;
            levels[level]++;
            return floor.cents();
        }
        return auction.floorCents();
    }

    void addTo(Hash hash) {
        hash.add(auctions);
        hash.add(learnt.sold);
        hash.add(learnt.cents);
        hash.add(old.sold);
        hash.add(old.cents);
        for (int count : levels) hash.add(count);
        hash.addFloat(old.cents == 0 ? 0 : (double) learnt.cents / old.cents - 1);
    }
}

// --- Setup

static final class Market {
    private final Rng rng = new Rng(91);
    // Fields are initialised in this order, which is the order of the draws.
    private final double[] countryWorth = Pool.COUNTRIES.stream().mapToDouble(_ -> 80 + rng.below(240)).toArray();
    private final double[] venueWorth = Pool.VENUES.stream().mapToDouble(_ -> 0.5 + rng.nextFloat()).toArray();
    private final double[] blockWorth = IntStream.range(0, 6).mapToDouble(_ -> 0.6 + rng.nextFloat() * 0.8).toArray();

    Auction drawAuction(int day) {
        int country = drawSkewed(countryWorth.length);
        int venue = drawSkewed(venueWorth.length);
        int block = rng.below(blockWorth.length);
        int floorCents = 30 + rng.below(100);
        double worth = countryWorth[country] * venueWorth[venue] * blockWorth[block] * (1 + 0.01 * day);
        int highest = 0;
        int second = 0;
        for (int bidders = rng.below(7); bidders > 0; bidders--) {
            double z = (rng.nextFloat() + rng.nextFloat() + rng.nextFloat() + rng.nextFloat() - 2) * 0.9;
            int bid = (int) Math.floor(worth * Maths.exp(z));
            if (bid > highest) {
                second = highest;
                highest = bid;
            } else if (bid > second) {
                second = bid;
            }
        }
        return new Auction(Pool.COUNTRIES.get(country), Pool.VENUES.get(venue), block, floorCents, highest, second);
    }

    /** An index below {@code n}; low ones are more likely. */
    private int drawSkewed(int n) {
        double u = rng.nextFloat();
        return (int) (u * u * n);
    }
}

void main(String[] args) {
    var market = new Market();
    var history = IntStream.range(0, DAYS)
            .mapToObj(day -> IntStream.range(0, AUCTIONS_PER_DAY).mapToObj(_ -> market.drawAuction(day)).toList())
            .toList();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int day = 14 + rng.below(14);
        int learningDays = 7 + rng.below(8);
        int least = 60 + rng.below(240);
        var segments = groupBySegment(history.subList(day - learningDays, day));
        var floors = learn(segments, least);

        var hash = new Hash();
        hash.add(segments.size());
        hash.add(floors.size());
        new TreeMap<>(floors).forEach((key, floor) -> {
            hash.addString(key);
            hash.add(floor.auctions());
            hash.add(floor.cents());
            hash.addFloat(floor.expected());
        });
        var replays = new HashMap<String, Replay>();
        for (var country : Pool.COUNTRIES) replays.put(country, new Replay());
        for (var auction : history.get(day)) replays.get(auction.country()).add(auction, floors);
        for (var country : Pool.COUNTRIES) replays.get(country).addTo(hash);
        return hash.value();
    });
}
