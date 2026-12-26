import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.stream.Collectors;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int TOURS = 8;
static final int STOPS = 250;
static final int MIN_SCREENS = 300;

static final double METRES_PER_DEGREE = 111_320;
static final double RADIAN = 0.017453292519943295;

static List<List<Stop>> makeCities() {
    var byCity = Pool.make(20_000, 3).stream().collect(Collectors.groupingBy(Screen::city, LinkedHashMap::new, Collectors.toList()));
    return byCity.values().stream().filter(screens -> screens.size() >= MIN_SCREENS).map(screens -> toStops(screens)).toList();
}

static List<Stop> toStops(List<Screen> screens) {
    double lat0 = screens.getFirst().lat();
    double lon0 = screens.getFirst().lon();
    double cosLat = Maths.cos(lat0 * RADIAN);
    return screens.stream().map(screen -> new Stop(
            screen.id(),
            (int) Math.floor((screen.lon() - lon0) * METRES_PER_DEGREE * cosLat + 0.5),
            (int) Math.floor((screen.lat() - lat0) * METRES_PER_DEGREE + 0.5))).toList();
}

static List<Stop> drawStops(Rng rng, List<Stop> city) {
    var stops = new ArrayList<>(city);
    for (int n = 0; n < STOPS; n++) Collections.swap(stops, n, n + rng.below(stops.size() - n));
    return stops.subList(0, STOPS);
}

void main(String[] args) {
    var cities = makeCities();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < TOURS; n++) {
            var stops = drawStops(rng, cities.get(rng.below(cities.size())));
            var tour = new Tour(new Distances(stops));
            hash.add(tour.length());
            tour.improve();
            hash.add(tour.twoOptMoves());
            hash.add(tour.orOptMoves());
            hash.add(tour.length());
            for (int stop : tour.order()) hash.add(stops.get(stop).id());
        }
        return hash.value();
    });
}
