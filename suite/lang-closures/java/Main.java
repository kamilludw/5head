import java.util.function.DoubleUnaryOperator;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int CHAINS = 500;
static final int PRICES = 2000;

/** Makers of rules, which go from a price to a price, in cents. {@code andThen} composes them. */
interface Rules {
    static DoubleUnaryOperator scale(double factor) {
        return price -> price * factor;
    }

    static DoubleUnaryOperator add(double amount) {
        return price -> price + amount;
    }

    static DoubleUnaryOperator clamp(double low, double high) {
        return price -> Math.min(Math.max(price, low), high);
    }

    static DoubleUnaryOperator roundTo(double step) {
        return price -> Math.floor(price / step + 0.5) * step;
    }

    static DoubleUnaryOperator when(double threshold, DoubleUnaryOperator above, DoubleUnaryOperator below) {
        return price -> price >= threshold ? above.applyAsDouble(price) : below.applyAsDouble(price);
    }

    // A lambda cannot change what it captures, so the two rules with state are objects.

    static DoubleUnaryOperator everyNth(int n, DoubleUnaryOperator rule) {
        return new DoubleUnaryOperator() {
            private int calls;

            @Override
            public double applyAsDouble(double price) {
                calls++;
                return calls % n == 0 ? rule.applyAsDouble(price) : price;
            }
        };
    }

    /** Pulls each price towards the mean of all it has seen. */
    static DoubleUnaryOperator towardsMean(double weight) {
        return new DoubleUnaryOperator() {
            private double count;
            private double mean;

            @Override
            public double applyAsDouble(double price) {
                count++;
                mean += (price - mean) / count;
                return price + (mean - price) * weight;
            }
        };
    }
}

static DoubleUnaryOperator drawSimpleRule(Rng rng) {
    return switch (rng.below(4)) {
        case 0 -> Rules.scale(0.8 + rng.nextFloat() * 0.4);
        case 1 -> Rules.add((rng.nextFloat() - 0.4) * 200);
        case 2 -> {
            double low = 50 + rng.nextFloat() * 400;
            yield Rules.clamp(low, low + 200 + rng.nextFloat() * 1500);
        }
        default -> Rules.roundTo(5 * (1 + rng.below(10)));
    };
}

// Arguments are evaluated from left to right, which is the order of the draws.
static DoubleUnaryOperator drawRule(Rng rng) {
    return switch (rng.below(8)) {
        case 4, 5 -> Rules.when(200 + rng.nextFloat() * 1200, drawSimpleRule(rng), drawSimpleRule(rng));
        case 6 -> Rules.everyNth(2 + rng.below(9), drawSimpleRule(rng));
        case 7 -> Rules.towardsMean(rng.nextFloat() * 0.5);
        default -> drawSimpleRule(rng);
    };
}

static DoubleUnaryOperator drawChain(Rng rng) {
    int length = 3 + rng.below(6);
    var chain = drawRule(rng);
    for (int n = 1; n < length; n++) chain = chain.andThen(drawRule(rng));
    return chain;
}

void main(String[] args) {
    Bench.run(args, i -> {
        var rng = new Rng(i);
        var chains = new DoubleUnaryOperator[CHAINS];
        for (int c = 0; c < CHAINS; c++) chains[c] = drawChain(rng);
        var totals = new double[CHAINS];
        for (int n = 0; n < PRICES; n++) {
            double price = 50 + rng.nextFloat() * 1950;
            for (int c = 0; c < CHAINS; c++) totals[c] += chains[c].applyAsDouble(price);
        }
        var hash = new Hash();
        for (double total : totals) hash.addFloat(total);
        return hash.value();
    });
}
