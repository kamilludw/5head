import java.util.Comparator;
import java.util.HashMap;
import java.util.Map;
import java.util.TreeMap;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final Comparator<Screen> BUSIEST_FIRST = Comparator.comparingInt(Screen::weeklyImpressions).reversed().thenComparingInt(Screen::id);

record Query(String country, String venueA, String venueB, int category, int maxFloor, int minImpressions, String tag, boolean portrait, int page) {
    static Query draw(Rng rng) {
        return new Query(
                Pool.COUNTRIES.get(rng.below(12)), Pool.VENUES.get(rng.below(16)), Pool.VENUES.get(rng.below(16)), rng.below(24),
                500 + rng.below(1500), rng.below(100_000), Pool.TAGS.get(rng.below(32)), rng.below(2) == 1, rng.below(5));
    }

    boolean matches(Screen s) {
        return !s.country().equals(country) && !s.venue().equals(venueA) && !s.venue().equals(venueB)
                && (s.blockedCategories() >>> category & 1) == 0
                && s.floorCents() <= maxFloor && s.weeklyImpressions() >= minImpressions
                && !s.tags().contains(tag)
                && (!portrait || s.height() > s.width());
    }
}

static void hashFacet(Hash hash, Map<String, Integer> facet) {
    new TreeMap<>(facet).forEach((key, count) -> {
        hash.addString(key);
        hash.add(count);
    });
}

void main(String[] args) {
    var pool = Pool.make(50_000, 1);

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < 10; n++) {
            var query = Query.draw(rng);
            var found = pool.stream().filter(query::matches).sorted(BUSIEST_FIRST).toList();
            var countries = new HashMap<String, Integer>();
            var venues = new HashMap<String, Integer>();
            var cities = new HashMap<String, Integer>();
            for (var screen : found) {
                countries.merge(screen.country(), 1, Integer::sum);
                venues.merge(screen.venue(), 1, Integer::sum);
                cities.merge(screen.city(), 1, Integer::sum);
            }

            hash.add(found.size());
            hashFacet(hash, countries);
            hashFacet(hash, venues);
            hashFacet(hash, cities);
            found.stream().skip(query.page() * 50L).limit(50).forEach(screen -> hash.add(screen.id()));
        }
        return hash.value();
    });
}
