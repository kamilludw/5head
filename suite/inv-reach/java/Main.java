import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int PLANS = 24;
static final int AUDIENCE = 200_000;
static final int WORDS = AUDIENCE / 32;
static final int REGISTER_BITS = 12;
static final int REGISTERS = 1 << REGISTER_BITS;
static final int MAX_RANK = 32 - REGISTER_BITS + 1;
static final int TOP_FREQUENCY = 10;

/** HyperLogLog's bias correction, 0.7213 / (1 + 1.079 / REGISTERS). */
static final double ALPHA = 0.7211100396160289;

static final double[] INVERSE_POWERS = IntStream.rangeClosed(0, MAX_RANK).mapToDouble(rank -> 1.0 / (1 << rank)).toArray();

/** Who saw one screen: exactly, and as a sketch. */
record Panel(int[] viewers, byte[] sketch) {
    static Panel of(Screen screen) {
        var rng = new Rng(screen.id());
        var viewers = new int[WORDS];
        var sketch = new byte[REGISTERS];
        for (int contact = 0; contact < screen.weeklyImpressions() / 4; contact++) {
            double u = rng.nextFloat();
            int person = (int) (u * u * AUDIENCE);
            viewers[person / 32] |= 1 << person % 32;
            int hash = mix(person + 1);
            int register = hash >>> 32 - REGISTER_BITS;
            // The guard bit ends the run of zeros where the hash does.
            int rank = Integer.numberOfLeadingZeros(hash << REGISTER_BITS | 1 << REGISTER_BITS - 1) + 1;
            sketch[register] = (byte) Math.max(sketch[register], rank);
        }
        return new Panel(viewers, sketch);
    }

    /** The murmur3 finaliser. */
    private static int mix(int h) {
        h = (h ^ h >>> 16) * 0x85ebca6b;
        h = (h ^ h >>> 13) * 0xc2b2ae35;
        return h ^ h >>> 16;
    }
}

/** The exact reach after each screen of the plan. */
static int[] reachCurve(List<Panel> plan) {
    var union = new int[WORDS];
    var curve = new int[plan.size()];
    for (int i = 0; i < curve.length; i++) {
        int[] viewers = plan.get(i).viewers();
        int reach = 0;
        for (int w = 0; w < WORDS; w++) {
            union[w] |= viewers[w];
            reach += Integer.bitCount(union[w]);
        }
        curve[i] = reach;
    }
    return curve;
}

/** How many people saw the plan once, twice, and so on; the last entry is {@code TOP_FREQUENCY} or more. */
static int[] frequencies(List<Panel> plan) {
    var contacts = new byte[AUDIENCE];
    for (var panel : plan) {
        int[] viewers = panel.viewers();
        for (int w = 0; w < WORDS; w++) {
            for (int word = viewers[w]; word != 0; word &= word - 1) contacts[w * 32 + Integer.numberOfTrailingZeros(word)]++;
        }
    }
    var people = new int[TOP_FREQUENCY + 1];
    for (byte n : contacts) people[Math.min(n, TOP_FREQUENCY)]++;
    return Arrays.copyOfRange(people, 1, people.length);
}

static double estimateReach(List<Panel> plan) {
    var union = new byte[REGISTERS];
    for (var panel : plan) {
        byte[] sketch = panel.sketch();
        for (int r = 0; r < REGISTERS; r++) union[r] = (byte) Math.max(union[r], sketch[r]);
    }
    double sum = 0;
    int zeros = 0;
    for (byte rank : union) {
        sum += INVERSE_POWERS[rank];
        if (rank == 0) zeros++;
    }
    double m = REGISTERS;
    double estimate = ALPHA * m * m / sum;
    return estimate <= 2.5 * m && zeros > 0 ? m * Maths.ln(m / zeros) : estimate;
}

static List<Panel> drawPlan(Rng rng, List<Panel> panels) {
    int size = 6 + rng.below(15);
    var chosen = new ArrayList<Integer>(size);
    while (chosen.size() < size) {
        int screen = rng.below(panels.size());
        if (!chosen.contains(screen)) chosen.add(screen);
    }
    return chosen.stream().map(panels::get).toList();
}

void main(String[] args) {
    var panels = Pool.make(400, 2).stream().map(Panel::of).toList();

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < PLANS; n++) {
            var plan = drawPlan(rng, panels);
            for (int reach : reachCurve(plan)) hash.add(reach);
            for (int people : frequencies(plan)) hash.add(people);
            hash.addFloat(estimateReach(plan));
        }
        return hash.value();
    });
}
