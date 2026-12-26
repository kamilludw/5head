import com.fasterxml.jackson.annotation.JsonProperty;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.function.Function;
import tools.jackson.core.JacksonException;

record Feeds(Feed<Weather> weather, Feed<List<Match>> fixtures, Feed<Stock> stock, Feed<Map<String, Price>> prices) {
    enum Sky {
        @JsonProperty("sun") SUN,
        @JsonProperty("cloud") CLOUD,
        @JsonProperty("rain") RAIN,
        @JsonProperty("snow") SNOW,
        @JsonProperty("fog") FOG
    }

    enum Status {
        @JsonProperty("ok") OK,
        @JsonProperty("unavailable") UNAVAILABLE
    }

    record Weather(int at, Sky sky, int tempDeci) {}

    record Match(int id, int at, String home, String away, int kickoff, Optional<Score> score) {
        boolean isLive() {
            return score.isPresent();
        }
    }

    record Stock(int at, Map<String, Integer> available) {}

    record Price(int cents, OptionalInt wasCents, int discountPct, int validUntil) {}

    static final class Feed<T> {
        final Status status;
        int kept;
        int rejected;
        final Map<String, T> byKey = new HashMap<>();

        Feed(Status status) {
            this.status = status;
        }
    }

    /** What the providers send, as UTF-8. */
    record Snapshot(byte[] weather, byte[] fixtures, byte[] stock, byte[] prices) {}

    record RawWeather(List<RawObservation> observations) {}

    record RawObservation(String city, int at, String code, OptionalInt tempDeci) {}

    record RawFixtures(List<RawMatch> matches) {}

    record RawMatch(int id, String country, String home, String away, int kickoff, String status, Optional<Score> score, int updatedAt) {}

    record Score(int home, int away) {}

    record RawStock(List<RawStore> stores) {}

    record RawStore(String city, int updatedAt, List<RawLevel> levels) {}

    record RawLevel(String sku, int qty, OptionalInt reserved) {}

    record RawPrices(List<RawPrice> prices) {}

    record RawPrice(String country, String sku, int cents, OptionalInt listCents, int validUntil) {}

    static Feeds load(Snapshot snapshot) {
        return new Feeds(
                load(snapshot.weather, RawWeather.class, Feeds::normaliseWeather),
                load(snapshot.fixtures, RawFixtures.class, Feeds::normaliseFixtures),
                load(snapshot.stock, RawStock.class, Feeds::normaliseStock),
                load(snapshot.prices, RawPrices.class, Feeds::normalisePrices));
    }

    private static <R, T> Feed<T> load(byte[] text, Class<R> type, Function<R, Feed<T>> normalise) {
        try {
            return normalise.apply(Json.MAPPER.readValue(text, type));
        } catch (JacksonException _) {
            return new Feed<>(Status.UNAVAILABLE);
        }
    }

    private static Optional<Sky> skyOf(String code) {
        return Optional.ofNullable(switch (code) {
            case "clear", "fair" -> Sky.SUN;
            case "partly", "overcast" -> Sky.CLOUD;
            case "drizzle", "showers" -> Sky.RAIN;
            case "sleet", "snow" -> Sky.SNOW;
            case "mist" -> Sky.FOG;
            default -> null;
        });
    }

    private static Feed<Weather> normaliseWeather(RawWeather raw) {
        var feed = new Feed<Weather>(Status.OK);
        for (var observation : raw.observations) {
            var sky = skyOf(observation.code);
            int tempDeci = observation.tempDeci.orElse(Integer.MAX_VALUE);
            if (sky.isEmpty() || Math.abs(tempDeci) > 600) {
                feed.rejected++;
                continue;
            }
            feed.kept++;
            var known = feed.byKey.get(observation.city);
            if (known == null || known.at < observation.at) feed.byKey.put(observation.city, new Weather(observation.at, sky.get(), tempDeci));
        }
        return feed;
    }

    private static Feed<List<Match>> normaliseFixtures(RawFixtures raw) {
        var feed = new Feed<List<Match>>(Status.OK);
        for (var m : raw.matches) {
            if (m.status.equals("final") || m.status.equals("postponed")) continue;
            boolean isLive = m.status.equals("live") && m.score.isPresent();
            if (!isLive && !m.status.equals("scheduled")) {
                feed.rejected++;
                continue;
            }
            feed.kept++;
            feed.byKey.computeIfAbsent(m.country, _ -> new ArrayList<>())
                    .add(new Match(m.id, m.updatedAt, m.home, m.away, m.kickoff, isLive ? m.score : Optional.empty()));
        }
        for (var matches : feed.byKey.values()) matches.sort(Comparator.comparingInt(Match::kickoff).thenComparingInt(Match::id));
        return feed;
    }

    private static Feed<Stock> normaliseStock(RawStock raw) {
        var feed = new Feed<Stock>(Status.OK);
        for (var store : raw.stores) {
            var available = new HashMap<String, Integer>();
            for (var level : store.levels) {
                if (level.qty < 0) {
                    feed.rejected++;
                    continue;
                }
                feed.kept++;
                available.put(level.sku, Math.max(0, level.qty - level.reserved.orElse(0)));
            }
            var known = feed.byKey.get(store.city);
            if (known == null || known.at < store.updatedAt) feed.byKey.put(store.city, new Stock(store.updatedAt, available));
        }
        return feed;
    }

    private static Feed<Map<String, Price>> normalisePrices(RawPrices raw) {
        var feed = new Feed<Map<String, Price>>(Status.OK);
        for (var p : raw.prices) {
            if (p.cents <= 0) {
                feed.rejected++;
                continue;
            }
            feed.kept++;
            int list = p.listCents.orElse(0);
            var price = list > p.cents
                    ? new Price(p.cents, p.listCents, (list - p.cents) * 100 / list, p.validUntil)
                    : new Price(p.cents, OptionalInt.empty(), 0, p.validUntil);
            feed.byKey.computeIfAbsent(p.country, _ -> new HashMap<>()).put(p.sku, price);
        }
        return feed;
    }
}
