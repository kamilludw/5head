import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.IntFunction;
import java.util.function.Supplier;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final long NOW = 1_798_000_000_000L;
static final int COUNT = 4096;
static final String USER_AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2";
static final List<String> COUNTRY_CODES = List.of("AUT", "BEL", "DNK", "EST", "ESP", "FIN", "FRA", "GBR", "IRL", "NLD", "NOR", "SWE");
/** In the order of the pool's venues. */
static final List<String> VENUE_TYPES = List.of(
        "transit.airports", "transit.buses.shelter", "leisure.cafes", "leisure.cinemas", "health.gyms", "retail.malls", "transit.subway", "office.lobbies",
        "retail.gas_stations", "leisure.bars", "transit.train_stations", "retail.convenience", "leisure.stadiums", "outdoor.urban_panels", "retail.grocery", "education.colleges");
static final List<String> CATEGORIES = List.of("IAB7-39", "IAB7-42", "IAB8-5", "IAB8-18", "IAB9-7", "IAB11-4", "IAB14-1", "IAB23", "IAB25-3", "IAB26", "IAB24");
static final List<String> CURRENCIES = List.of("EUR", "GBP", "DKK", "NOK", "SEK");
static final List<String> PUBLISHERS = List.of("Café Média", "Nordlicht \"Außen\"", "Señal & Co", "Big Screen 🎬");

/** The ten ways in which one request in ten is broken. */
enum Defect {
    CUT, TYPE, ID, DOOH, TMAX, AT, CUR, VENUE, IMP, MEDIA;

    static final List<Defect> ALL = List.of(values());
}

static <T> T pick(Rng rng, List<T> from) {
    return from.get(rng.below(from.size()));
}

/** Null every second time on average. */
static Object maybe(Rng rng, Supplier<Object> value) {
    return rng.below(2) == 0 ? value.get() : null;
}

static List<Object> list(int count, IntFunction<Object> item) {
    return IntStream.range(0, count).mapToObj(item).toList();
}

/** Names and values in turn. Members that are null are left out. */
static Map<String, Object> object(Object... members) {
    var object = new LinkedHashMap<String, Object>();
    for (int k = 0; k < members.length; k += 2) {
        if (members[k + 1] != null) object.put((String) members[k], members[k + 1]);
    }
    return object;
}

// Arguments are evaluated from left to right, which is the order of the draws.

/** One request as UTF-8. */
static byte[] makeRequest(Rng rng, Screen s) {
    var defect = rng.below(10) == 0 ? pick(rng, Defect.ALL) : null;
    byte[] text = Json.MAPPER.writeValueAsBytes(object(
            "at", defect == Defect.AT ? (Object) 7 : maybe(rng, () -> 1 + rng.below(3)),
            "badv", maybe(rng, () -> list(rng.below(6), _ -> "brand" + rng.below(500) + ".example")),
            "bcat", maybe(rng, () -> list(rng.below(8), _ -> pick(rng, CATEGORIES))),
            "cur", defect == Defect.CUR ? List.of("XBT") : maybe(rng, () -> List.of(pick(rng, CURRENCIES), "USD")),
            "device", rng.below(8) != 0 ? makeDevice(rng, s) : null,
            "dooh", defect != Defect.DOOH ? makeDooh(rng, s, defect == Defect.VENUE) : null,
            "id", defect != Defect.ID ? makeId(rng) : null,
            "imp", list(defect == Defect.IMP ? 0 : 1 + rng.below(4), n -> makeImp(rng, s, n + 1, defect == Defect.MEDIA)),
            "regs", object("coppa", 0, "ext", object("gdpr", rng.below(2)), "gpp_sid", List.of(2, 6)),
            "source", maybe(rng, () -> makeSource(rng)),
            "test", maybe(rng, () -> rng.below(2)),
            "tmax", switch (defect) {
                case TMAX -> 40;
                case TYPE -> "120";
                case null, default -> maybe(rng, () -> 100 + rng.below(400));
            }));
    return defect == Defect.CUT ? Arrays.copyOf(text, text.length - 1) : text;
}

static String makeId(Rng rng) {
    return String.join("-", IntStream.range(0, 4).mapToObj(_ -> Integer.toString(10_000_000 + rng.below(90_000_000))).toList());
}

static Object makeDevice(Rng rng, Screen s) {
    return object(
            "devicetype", 8,
            "geo", maybe(rng, () -> object(
                    "city", s.city(),
                    "country", COUNTRY_CODES.get(Pool.COUNTRIES.indexOf(s.country())),
                    "lat", (long) Math.floor(s.lat() * 1_000_000),
                    "lon", (long) Math.floor(s.lon() * 1_000_000),
                    "type", 1)),
            "h", s.height(),
            "ifa", makeId(rng),
            "ip", "10." + rng.below(256) + "." + rng.below(256) + "." + rng.below(256),
            "os", "Linux",
            "ua", USER_AGENT,
            "w", s.width());
}

static Object makeDooh(Rng rng, Screen s, boolean unknownVenue) {
    return object(
            "domain", "screens.example.com",
            "id", s.code(),
            "name", s.name(),
            "publisher", object("id", "pub-" + rng.below(200), "name", pick(rng, PUBLISHERS)),
            "venuetype", unknownVenue ? List.of("space.station") : List.of("partner.custom", VENUE_TYPES.get(Pool.VENUES.indexOf(s.venue()))),
            "venuetypetax", 1);
}

static Object makeSource(Rng rng) {
    return object(
            "fd", 1,
            "schain", object(
                    "complete", 1,
                    "nodes", list(1 + rng.below(3), n -> object("asi", "ssp" + n + ".example", "hp", 1, "sid", Integer.toString(rng.below(100_000)))),
                    "ver", "1.0"),
            "tid", makeId(rng));
}

static Object makeImp(Rng rng, Screen s, int number, boolean withoutMedia) {
    boolean isBanner = !withoutMedia && rng.below(3) == 0;
    boolean isVideo = !withoutMedia && !isBanner;
    return object(
            "banner", isBanner ? object("h", s.height(), "mimes", List.of("image/jpeg", "image/png"), "w", s.width()) : null,
            "bidfloor", maybe(rng, () -> rng.below(20_000_000) - 500_000),
            "bidfloorcur", maybe(rng, () -> pick(rng, CURRENCIES)),
            "dt", maybe(rng, () -> NOW / 1000 + rng.below(600)),
            "id", Integer.toString(number),
            "instl", 1,
            "pmp", maybe(rng, () -> object("deals", list(1 + rng.below(3), _ -> makeDeal(rng)), "private_auction", rng.below(2))),
            "qty", maybe(rng, () -> object("multiplier", 100 + rng.below(20_000), "sourcetype", 1)),
            "secure", 1,
            "video", isVideo ? makeVideo(rng, s) : null);
}

static Object makeVideo(Rng rng, Screen s) {
    return object(
            "h", s.height(),
            "maxduration", maybe(rng, () -> 10 + rng.below(20)),
            "mimes", List.of("video/mp4", "video/webm"),
            "minduration", maybe(rng, () -> 3 + rng.below(9)),
            "protocols", List.of(2, 3, 5, 6),
            "w", s.width());
}

static Object makeDeal(Rng rng) {
    return object(
            "at", maybe(rng, () -> 1 + rng.below(3)),
            "bidfloor", maybe(rng, () -> rng.below(20_000_000)),
            "id", "deal-" + rng.below(5000),
            "wseat", maybe(rng, () -> list(1 + rng.below(3), _ -> "seat-" + rng.below(90))));
}

void main(String[] args) {
    var setup = new Rng(3);
    var requests = Pool.make(COUNT, 1).stream().map(screen -> makeRequest(setup, screen)).toList();

    Bench.run(args, i -> {
        var hash = new Hash();
        int start = new Rng(i).below(COUNT);
        for (int k = 0; k < 3000; k++) {
            var reply = Translator.translate(requests.get((start + k) % COUNT), NOW + 60_000L * i + k);
            byte[] text = Json.MAPPER.writeValueAsBytes(reply);
            if (i % 8 == 7) hash.addBytes(text);
            else hash.add(text.length);
        }
        return hash.value();
    });
}
