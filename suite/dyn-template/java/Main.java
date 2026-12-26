import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final long NOW = 1_798_000_000;
static final List<String> BRANDS = List.of("Café \"Noir\"", "Ben & Søn's", "Fish <&> Chips", "Smørrebrød Hús", "Brød & Co", "L'Été");
static final List<String> WEATHERS = List.of("sunny", "cloudy", "rain", "snow", "fog");
static final List<String> ALERTS = List.of("", "", "Wind > 90 km/h", "Black ice: don't drive", "Heat & smog");
static final List<String> TRAINS = List.of("IC", "RE", "S");
static final List<String> PLACES = List.of("Århus", "Köln", "Málaga", "Bath & Wells", "King's Lynn", "Tromsø", "Oslo S", "Paris-Est", "Gent");
static final List<String> COURSES = List.of("Déjeuner", "Drinks", "Sweet & small");
static final List<String> DISHES = List.of("Flat white", "Mac & cheese", "Crème brûlée", "Shepherd's pie", "Soup \"du jour\"", "Rösti", "Bao <spicy>");
static final List<String> LABELS = List.of("vegan", "gluten-free", "new!", "< 500 kcal");
static final List<String> PRODUCTS = List.of("Umbrella", "Earbuds \"Pro\"", "Rain coat", "Men's boots", "Sun cream 50+", "Thermos & cup");
static final List<String> TEAMS = List.of("Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City");

static Value pick(Rng rng, List<String> from) {
    return Value.of(from.get(rng.below(from.size())));
}

/** {@code least} to {@code least + extra} items. */
static Value list(Rng rng, int least, int extra, Supplier<Value> item) {
    int count = least + rng.below(extra + 1);
    var items = new ArrayList<Value>(count);
    for (int k = 0; k < count; k++) items.add(item.get());
    return new Value.Items(items);
}

static Value makeFeed(Rng rng) {
    return new Value.Members(Map.of(
            "brand", pick(rng, BRANDS),
            "now", Value.of(NOW + rng.below(86_400)),
            "weather", new Value.Members(Map.of(
                    "kind", pick(rng, WEATHERS),
                    "high", Value.of(rng.below(35) - 5),
                    "alert", pick(rng, ALERTS),
                    "days", list(rng, 5, 5, () -> makeDay(rng)))),
            "departures", list(rng, 6, 6, () -> makeDeparture(rng)),
            "menu", list(rng, 2, 1, () -> makeCourse(rng)),
            "offers", list(rng, 4, 5, () -> makeOffer(rng)),
            "fixtures", list(rng, 6, 6, () -> makeFixture(rng))));
}

static Value makeDay(Rng rng) {
    return new Value.Members(Map.of(
            "at", Value.of(NOW + rng.below(10) * 86_400),
            "kind", pick(rng, WEATHERS),
            "high", Value.of(rng.below(35) - 5),
            "low", Value.of(rng.below(20) - 15),
            "rain", Value.of(rng.below(3) * rng.below(20))));
}

static Value makeDeparture(Rng rng) {
    return new Value.Members(Map.of(
            "at", Value.of(NOW + rng.below(7200)),
            "line", Value.of(TRAINS.get(rng.below(3)) + " " + (1 + rng.below(99))),
            "to", pick(rng, PLACES),
            "via", list(rng, 0, 3, () -> pick(rng, PLACES)),
            "platform", Value.of(1 + rng.below(24)),
            "delay", Value.of(rng.below(3) == 0 ? rng.below(40) : 0)));
}

static Value makeCourse(Rng rng) {
    return new Value.Members(Map.of(
            "title", pick(rng, COURSES),
            "dishes", list(rng, 4, 4, () -> makeDish(rng))));
}

static Value makeDish(Rng rng) {
    return new Value.Members(Map.of(
            "name", pick(rng, DISHES),
            "price", Value.of(250 + rng.below(2500)),
            "hot", Value.of(rng.below(4) == 0),
            "labels", list(rng, 0, 2, () -> pick(rng, LABELS))));
}

static Value makeOffer(Rng rng) {
    return new Value.Members(Map.of(
            "sku", Value.of(rng.below(1_000_000)),
            "name", pick(rng, PRODUCTS),
            "price", Value.of(99 + rng.below(150_000)),
            "was", Value.of(rng.below(2) * (150_000 + rng.below(100_000))),
            "left", Value.of(rng.below(3) == 0 ? 1 + rng.below(9) : 0),
            "ends", Value.of(NOW + rng.below(1_000_000))));
}

static Value makeFixture(Rng rng) {
    return new Value.Members(Map.of(
            "home", pick(rng, TEAMS),
            "away", pick(rng, TEAMS),
            "at", Value.of(NOW + rng.below(86_400)),
            "live", Value.of(rng.below(3) == 0),
            "goals", Value.of(rng.below(5)),
            "against", Value.of(rng.below(5)),
            "minute", Value.of(1 + rng.below(90)),
            "stake", Value.of(rng.below(2_000_000))));
}

static Value screenScope(Screen screen) {
    return new Value.Members(Map.of("screen", new Value.Members(Map.of(
            "code", Value.of(screen.code()),
            "name", Value.of(screen.name()),
            "city", Value.of(screen.city()),
            "venue", Value.of(screen.venue()),
            "width", Value.of(screen.width()),
            "height", Value.of(screen.height()),
            "portrait", Value.of(screen.height() > screen.width()),
            "tags", new Value.Items(screen.tags().stream().map(Value::of).toList())))));
}

void main(String[] args) {
    var pool = Pool.make(5000, 1);

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        var templates = Templates.SOURCES.stream().map(Template::parse).toList();
        var feeds = new HashMap<String, Value>();
        for (var country : Pool.COUNTRIES) feeds.put(country, makeFeed(rng));
        for (int n = 0; n < 4000; n++) {
            var screen = pool.get(rng.below(pool.size()));
            String html = templates.get(n % templates.size()).render(List.of(feeds.get(screen.country()), screenScope(screen)));
            byte[] bytes = html.getBytes(StandardCharsets.UTF_8);
            if (i % 8 == 7) hash.addBytes(bytes);
            else hash.add(bytes.length);
        }
        return hash.value();
    });
}
