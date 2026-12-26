import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final List<String> CODES = List.of("clear", "fair", "partly", "overcast", "drizzle", "showers", "sleet", "snow", "mist", "haze");
static final List<String> TEAMS = List.of("Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City");
static final List<String> STATUSES = List.of("live", "live", "scheduled", "scheduled", "scheduled", "final", "postponed", "suspended");
static final List<String> SKUS = List.of("umbrella", "lemonade", "scarf", "flat-white", "poncho", "sun-cream", "gloves", "iced-tea", "boots", "cap", "muffin", "thermos");

record Document(int now, List<FeedState> feeds, List<Decision> decisions) {}

record FeedState(String name, Feeds.Status status, int kept, int rejected) {
    static FeedState of(String name, Feeds.Feed<?> feed) {
        return new FeedState(name, feed.status, feed.kept, feed.rejected);
    }
}

static int takenAt(int s) {
    return 1_798_020_000 + s * 10_800;
}

static String pick(Rng rng, List<String> from) {
    return from.get(rng.below(from.size()));
}

static Feeds.Snapshot makeSnapshot(int s, List<String> cities) {
    var rng = new Rng(100 + s);
    int now = takenAt(s);
    // Arguments are evaluated from left to right, which is the order of the draws.
    var observations = new ArrayList<Feeds.RawObservation>();
    for (int n = 0; n < 2 * cities.size(); n++) {
        observations.add(new Feeds.RawObservation(cities.get(n % cities.size()), now - rng.below(3600), pick(rng, CODES), drawTemperature(rng)));
    }
    var matches = new ArrayList<Feeds.RawMatch>();
    for (int id = 0; id < 200; id++) {
        matches.add(new Feeds.RawMatch(
                id, pick(rng, Pool.COUNTRIES), pick(rng, TEAMS), pick(rng, TEAMS), now - 7200 + rng.below(43_200), pick(rng, STATUSES),
                rng.below(4) == 0 ? Optional.empty() : Optional.of(new Feeds.Score(rng.below(5), rng.below(5))), now - rng.below(900)));
    }
    var stores = new ArrayList<Feeds.RawStore>();
    for (var city : cities) stores.add(drawStore(rng, city, now));
    for (int n = 0; n < cities.size(); n += 10) stores.add(drawStore(rng, cities.get(n), now));
    var prices = new ArrayList<Feeds.RawPrice>();
    for (var country : Pool.COUNTRIES) {
        for (var sku : SKUS) {
            prices.add(new Feeds.RawPrice(
                    country, sku, rng.below(3000) - 50, rng.below(2) == 0 ? OptionalInt.of(1500 + rng.below(2500)) : OptionalInt.empty(),
                    now - 600 + rng.below(20_000)));
        }
    }

    var texts = new byte[][] {
        Json.MAPPER.writeValueAsBytes(new Feeds.RawWeather(observations)),
        Json.MAPPER.writeValueAsBytes(new Feeds.RawFixtures(matches)),
        Json.MAPPER.writeValueAsBytes(new Feeds.RawStock(stores)),
        Json.MAPPER.writeValueAsBytes(new Feeds.RawPrices(prices)),
    };
    if (s < texts.length) texts[s] = Arrays.copyOf(texts[s], texts[s].length - 2);
    return new Feeds.Snapshot(texts[0], texts[1], texts[2], texts[3]);
}

static OptionalInt drawTemperature(Rng rng) {
    return switch (rng.below(20)) {
        case 0 -> OptionalInt.empty();
        case 1 -> OptionalInt.of(9999);
        default -> OptionalInt.of(rng.below(480) - 120);
    };
}

static Feeds.RawStore drawStore(Rng rng, String city, int now) {
    int updatedAt = now - rng.below(4500);
    var levels = new ArrayList<Feeds.RawLevel>();
    for (var sku : SKUS) {
        levels.add(new Feeds.RawLevel(sku, rng.below(40) - 2, rng.below(3) == 0 ? OptionalInt.of(rng.below(8)) : OptionalInt.empty()));
    }
    return new Feeds.RawStore(city, updatedAt, levels);
}

void main(String[] args) {
    var pool = Pool.make(25_000, 1);
    var cities = pool.stream().map(Screen::city).distinct().toList();
    var snapshots = IntStream.range(0, 7).mapToObj(s -> makeSnapshot(s, cities)).toList();

    Bench.run(args, i -> {
        int now = takenAt(i % 7) + new Rng(i).below(1800);
        var feeds = Feeds.load(snapshots.get(i % 7));
        var states = List.of(
                FeedState.of("weather", feeds.weather()), FeedState.of("fixtures", feeds.fixtures()),
                FeedState.of("stock", feeds.stock()), FeedState.of("prices", feeds.prices()));
        var decisions = new ArrayList<Decision>(pool.size());
        for (var screen : pool) decisions.add(Decision.of(screen, Campaign.ALL.get((screen.id() + i) % 4), feeds, now));

        var hash = new Hash();
        byte[] text = Json.MAPPER.writeValueAsBytes(new Document(now, states, decisions));
        if (i % 8 == 7) hash.addBytes(text);
        else hash.add(text.length);
        return hash.value();
    });
}
