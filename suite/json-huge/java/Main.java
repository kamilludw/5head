import java.util.List;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.function.IntFunction;
import java.util.function.Supplier;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int SITES_PER_NETWORK = 160;
static final List<String> NETWORKS = List.of("Nordlicht Außenwerbung", "Café Média", "Gebrüder \"Groß\" & Söhne", "Österreich Plakat", "Señal Urbana", "Tromsø Skjerm", "Big Screen 🎬 Co", "Škoda & Čapek");
static final List<String> LABELS = List.of("Foyer – north", "Główne wejście", "Lift \"B\"", "Quai n° 4", "Food court ☕", "Übergang Süd", "Rolltreppe ↑", "Kassen 1/2");
static final List<String> NOTES = List.of("Ring \"Haus C\",\nthen ask for Zoë.", "Path: C:\\signage\\player", "Ladder needed\t(3 m)", "Clé à la réception", "Gate closes at 18:00", "Пропуск нужен");

static String pick(Rng rng, List<String> from) {
    return from.get(rng.below(from.size()));
}

static <T> Optional<T> when(boolean condition, Supplier<T> value) {
    return condition ? Optional.of(value.get()) : Optional.empty();
}

/** Items for the numbers from 1 to {@code count}. */
static <T> List<T> list(int count, IntFunction<T> item) {
    return IntStream.rangeClosed(1, count).mapToObj(item).toList();
}

// Arguments are evaluated from left to right, which is the order of the draws.

static Catalogue makeCatalogue(List<Screen> pool) {
    var rng = new Rng(2);
    return new Catalogue("Überblick \"Alles\" \\ Tout", 1_798_000_000, list(pool.size() / SITES_PER_NETWORK, id -> new Catalogue.Network(
            id, pick(rng, NETWORKS) + " " + id,
            new Catalogue.Contact("sales" + id + "@example.com", when(rng.below(3) != 0, () -> "+00 " + (100_000 + rng.below(900_000)))),
            pool.subList((id - 1) * SITES_PER_NETWORK, id * SITES_PER_NETWORK).stream().map(screen -> makeSite(rng, screen)).toList())));
}

static Catalogue.Site makeSite(Rng rng, Screen s) {
    return new Catalogue.Site(
            "SITE-" + s.id(),
            new Catalogue.Address(s.name(), when(rng.below(4) != 0, () -> Integer.toString(10_000 + rng.below(90_000))), s.city(), s.country()),
            s.venue(), new Catalogue.Position((int) Math.floor(s.lat() * 1_000_000), (int) Math.floor(s.lon() * 1_000_000)),
            when(rng.below(3) == 0, () -> pick(rng, NOTES)), list(1 + rng.below(3), number -> makePanel(rng, s, s.code() + "-" + number)));
}

static Catalogue.Panel makePanel(Rng rng, Screen s, String code) {
    return new Catalogue.Panel(
            code, when(rng.below(3) != 0, () -> pick(rng, LABELS)), new Catalogue.Size(s.width(), s.height()), rng.below(5) == 0,
            when(rng.below(4) != 0, () -> "20" + (10 + rng.below(16)) + "-0" + (1 + rng.below(9)) + "-" + (10 + rng.below(19))),
            list(7, _ -> new Catalogue.Hours(rng.below(9), 18 + rng.below(7))), makeRates(rng, s), s.weeklyImpressions() + rng.below(50_000),
            list(rng.below(5), _ -> rng.below(24)), s.tags(),
            when(rng.below(3) != 0, () -> list(1 + rng.below(3), number -> makePhoto(rng, code, number))));
}

static List<Catalogue.Rate> makeRates(Rng rng, Screen s) {
    var dayparts = Stream.of(Catalogue.Daypart.values()).filter(_ -> rng.below(4) != 0).toList();
    return dayparts.stream()
            .map(daypart -> new Catalogue.Rate(
                    daypart, s.floorCents() + rng.below(1500), rng.below(2) != 0 ? OptionalInt.of(rng.below(200_000)) : OptionalInt.empty()))
            .toList();
}

static Catalogue.Photo makePhoto(Rng rng, String code, int number) {
    return new Catalogue.Photo(
            "https://img.example.com/" + code + "/" + number + ".jpg?v=" + rng.below(1000), 400 * (1 + rng.below(4)), 300 * (1 + rng.below(4)));
}

void main(String[] args) {
    byte[] source = Json.MAPPER.writeValueAsBytes(makeCatalogue(Pool.make(8000, 1)));

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var query = new Report.Query(rng.below(100_000), pick(rng, Pool.VENUES), rng.below(100_000), rng.below(40));
        var catalogue = Json.MAPPER.readValue(source, Catalogue.class);
        var hash = new Hash();
        byte[] text = Json.MAPPER.writeValueAsBytes(Report.of(catalogue, query));
        if (i % 8 == 7) hash.addBytes(text);
        else hash.add(text.length);
        return hash.value();
    });
}
