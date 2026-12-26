package lib;

import java.util.ArrayList;
import java.util.List;

public final class Pool {
    public static final int CATEGORY_COUNT = 24;
    public static final int CITY_COUNT = 120;

    public static final List<String> COUNTRIES = List.of("AT", "BE", "DK", "EE", "ES", "FI", "FR", "GB", "IE", "NL", "NO", "SE");
    public static final List<String> VENUES = List.of("airport", "bus_shelter", "cafe", "cinema", "gym", "mall", "metro", "office", "petrol", "pub", "rail", "retail", "stadium", "street", "supermarket", "university");
    public static final List<String> TAGS = List.of("24h", "accessible", "atrium", "audio", "bright", "canopy", "central", "corner", "curved", "dimmed", "double", "eyelevel", "food", "footfall", "heritage", "highway", "indoor", "landmark", "leisure", "night", "outdoor", "park", "premium", "queue", "riverside", "roadside", "school", "seaside", "station", "tourist", "transit", "weekend");

    private static final List<Size> SIZES = List.of(new Size(1080, 1920), new Size(1920, 1080), new Size(768, 1366), new Size(1280, 720), new Size(2160, 3840));
    private static final List<String> SYLLABLES = List.of("bar", "cor", "dun", "el", "fen", "gar", "hol", "ing", "jor", "kir", "lun", "mar", "nor", "os", "pel", "quin", "ros", "sund", "tor", "ul", "ver", "wick", "yar", "zel");
    private static final List<String> STREETS = List.of("Harbour", "Station", "Market", "Church", "Mill", "Castle", "Bridge", "Garden", "King", "Queen", "North", "South");

    private Pool() {}

    private record Size(int width, int height) {}

    private record City(String name, String country, double lat, double lon) {}

    private static List<City> makeCities() {
        var rng = new Rng(7);
        var cities = new ArrayList<City>(CITY_COUNT);
        for (int i = 0; i < CITY_COUNT; i++) {
            String name = SYLLABLES.get(rng.below(24)) + SYLLABLES.get(rng.below(24)) + SYLLABLES.get(rng.below(24));
            cities.add(new City(
                    Character.toUpperCase(name.charAt(0)) + name.substring(1) + "-" + i, COUNTRIES.get(i % COUNTRIES.size()),
                    37 + rng.nextFloat() * 28, -9 + rng.nextFloat() * 38));
        }
        return cities;
    }

    /** The same pool in every language for the same count and seed. */
    public static List<Screen> make(int count, int seed) {
        var cities = makeCities();
        var rng = new Rng(seed);
        var pool = new ArrayList<Screen>(count);
        for (int id = 1; id <= count; id++) pool.add(makeScreen(id, cities, rng));
        return pool;
    }

    private static Screen makeScreen(int id, List<City> cities, Rng rng) {
        // Squaring skews screens towards the first cities.
        double u = rng.nextFloat();
        var city = cities.get((int) (u * u * CITY_COUNT));
        double angle = rng.nextFloat() * 6.283185307179586;
        double distance = rng.nextFloat() * 0.15;
        var size = SIZES.get(rng.below(5));
        int openHour = rng.below(4) == 0 ? 0 : 5 + rng.below(4);
        // Arguments are evaluated from left to right, which is the order of the draws.
        return new Screen(
                id, "SCR-%06d".formatted(id), STREETS.get(rng.below(12)) + " Street " + (1 + rng.below(300)), city.country(), city.name(),
                city.lat() + distance * Maths.sin(angle), city.lon() + distance * Maths.cos(angle), VENUES.get(rng.below(16)), size.width(), size.height(),
                50 + rng.below(1950), 500 + rng.below(1000) * rng.below(400), openHour, openHour == 0 ? 24 : 20 + rng.below(5),
                rng.next() & rng.next() & rng.next() & 0xffffff, makeTags(rng));
    }

    private static List<String> makeTags(Rng rng) {
        int start = rng.below(32);
        int count = rng.below(5);
        var tags = new ArrayList<String>(count);
        for (int k = 0; k < count; k++) tags.add(TAGS.get((start + k * 7) % 32));
        return tags;
    }
}
