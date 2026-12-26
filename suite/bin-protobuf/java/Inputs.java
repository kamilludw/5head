import java.util.List;
import java.util.Locale;
import java.util.stream.IntStream;
import java.util.stream.LongStream;
import lib.Pool;
import lib.Rng;

/** Arguments are evaluated from left to right, which is the order of the draws. */
final class Inputs {
    private static final List<String> PLACES = List.of("", "Main hall", "Café am Bahnhof", "Østre gate", "駅前 2番", "Rooftop 🌇 west");

    private final Rng rng = new Rng(1);

    private Inputs() {}

    record Input(Request request, Trace trace) {}

    static List<Input> make(int count) {
        var inputs = new Inputs();
        return Pool.make(count, 1).stream().map(screen -> new Input(inputs.makeRequest(screen), inputs.makeTrace())).toList();
    }

    private Request makeRequest(lib.Screen screen) {
        return new Request(
                String.format(Locale.US, "%08x-%08x", rng.next(), rng.next()), 0, rng.below(10) == 0, makeScreen(screen),
                IntStream.rangeClosed(1, 1 + rng.below(3)).mapToObj(this::makeSpot).toList(),
                LongStream.generate(() -> rng.below(1000)).limit(rng.below(20)).toArray(),
                IntStream.range(0, rng.below(6)).mapToObj(_ -> "brand" + rng.below(500) + ".example").toList());
    }

    private Request.Screen makeScreen(lib.Screen screen) {
        var place = PLACES.get(rng.below(PLACES.size()));
        var token = new byte[16];
        for (int n = 0; n < token.length; n++) token[n] = (byte) rng.below(256);
        return new Request.Screen(
                screen.code(), place, (long) Math.floor(screen.lat() * 1_000_000), (long) Math.floor(screen.lon() * 1_000_000),
                screen.width(), screen.height(), token);
    }

    private Request.Spot makeSpot(int id) {
        return new Request.Spot(
                id, rng.below(2000) / 100.0, 1 + rng.nextFloat() * 40,
                LongStream.generate(() -> 1000 * (5 + rng.below(26))).limit(1 + rng.below(4)).toArray(),
                IntStream.range(0, rng.below(4)).mapToObj(_ -> makeDeal()).toList());
    }

    private Request.Deal makeDeal() {
        return new Request.Deal("deal-" + rng.below(100_000), rng.below(5000) / 100.0, (long) Math.floor((rng.nextFloat() - 0.5) * (1L << 50)));
    }

    private Trace makeTrace() {
        return new Trace((long) Math.floor(rng.nextFloat() * (1L << 52)), rng.below(64), "edge-" + rng.below(40));
    }
}
