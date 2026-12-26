import java.util.ArrayList;
import java.util.List;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Rng;

static final int TRAINING_ROWS = 50_000;
static final int ROWS = 60_000;
static final int EPOCHS = 4;
static final int BINS = 10;
static final int TAGS = 32;
static final int NUMERIC_FEATURES = 2;
/** Values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen. */
static final List<Integer> FIELD_SIZES = List.of(12, 16, 24, 7, 5, 24, 120, 500, 2000, 10_000);
static final int FIELD_FEATURES = 12_708;
static final int FIRST_TAG = 1 + FIELD_FEATURES;
static final int FEATURES = FIRST_TAG + TAGS + NUMERIC_FEATURES;

record Entry(int feature, double value) {}

record Row(List<Entry> entries, boolean accepted) {}

record Evaluation(double logLoss, int right) {}

static final class Bin {
    int rows;
    int accepted;
    double predicted;
}

/** Row r has the entries starts[r] up to starts[r + 1]. */
static final class SparseRows {
    final int[] starts;
    final int[] features;
    final double[] values;
    final boolean[] accepted;

    SparseRows(List<Row> rows) {
        starts = new int[rows.size() + 1];
        accepted = new boolean[rows.size()];
        for (int r = 0; r < rows.size(); r++) {
            starts[r + 1] = starts[r] + rows.get(r).entries.size();
            accepted[r] = rows.get(r).accepted;
        }
        features = rows.stream().flatMap(row -> row.entries.stream()).mapToInt(Entry::feature).toArray();
        values = rows.stream().flatMap(row -> row.entries.stream()).mapToDouble(Entry::value).toArray();
    }

    int count() {
        return accepted.length;
    }
}

static final class Model {
    final double[] weights = new double[FEATURES];

    double predict(SparseRows rows, int row) {
        double score = 0;
        for (int k = rows.starts[row]; k < rows.starts[row + 1]; k++) score += weights[rows.features[k]] * rows.values[k];
        return sigmoid(score);
    }

    void learn(SparseRows rows, int row, double rate, double decay) {
        double slope = predict(rows, row) - (rows.accepted[row] ? 1 : 0);
        for (int k = rows.starts[row]; k < rows.starts[row + 1]; k++) {
            int feature = rows.features[k];
            weights[feature] -= rate * (slope * rows.values[k] + decay * weights[feature]);
        }
    }
}

static double sigmoid(double x) {
    return 1 / (1 + Maths.exp(-x));
}

static List<Entry> drawEntries(Rng rng) {
    var entries = new ArrayList<Entry>();
    entries.add(new Entry(0, 1));
    int first = 1;
    for (int size : FIELD_SIZES) {
        double u = rng.nextFloat();
        entries.add(new Entry(first + (int) (u * u * size), 1));
        first += size;
    }
    int start = rng.below(TAGS);
    int count = rng.below(5);
    for (int k = 0; k < count; k++) entries.add(new Entry(FIRST_TAG + (start + 7 * k) % TAGS, 1));
    for (int n = 0; n < NUMERIC_FEATURES; n++) entries.add(new Entry(FIRST_TAG + TAGS + n, rng.nextFloat() * 2 - 1));
    return entries;
}

static SparseRows makeRows() {
    var weightRng = new Rng(1);
    var hidden = new double[FEATURES];
    for (int f = 0; f < FEATURES; f++) hidden[f] = (weightRng.nextFloat() + weightRng.nextFloat() + weightRng.nextFloat() - 1.5) * 1.2;

    var rng = new Rng(2);
    var rows = new ArrayList<Row>(ROWS);
    for (int r = 0; r < ROWS; r++) {
        var entries = drawEntries(rng);
        double score = 0;
        for (var entry : entries) score += hidden[entry.feature] * entry.value;
        rows.add(new Row(entries, rng.nextFloat() < sigmoid(score)));
    }
    return new SparseRows(rows);
}

static void shuffle(int[] order, Rng rng) {
    for (int k = order.length - 1; k > 0; k--) {
        int other = rng.below(k + 1);
        int moved = order[k];
        order[k] = order[other];
        order[other] = moved;
    }
}

static Evaluation evaluate(Model model, SparseRows rows) {
    double loss = 0;
    int right = 0;
    for (int row = TRAINING_ROWS; row < rows.count(); row++) {
        double p = model.predict(rows, row);
        boolean accepted = rows.accepted[row];
        loss -= Maths.ln(Math.max(accepted ? p : 1 - p, 1e-15));
        if (p >= 0.5 == accepted) right++;
    }
    return new Evaluation(loss / (rows.count() - TRAINING_ROWS), right);
}

static List<Bin> calibrate(Model model, SparseRows rows) {
    var bins = Stream.generate(Bin::new).limit(BINS).toList();
    for (int row = TRAINING_ROWS; row < rows.count(); row++) {
        double p = model.predict(rows, row);
        var bin = bins.get(Math.min(BINS - 1, (int) (p * BINS)));
        bin.rows++;
        if (rows.accepted[row]) bin.accepted++;
        bin.predicted += p;
    }
    return bins;
}

void main(String[] args) {
    var rows = makeRows();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        double startRate = 0.05 + rng.nextFloat() * 0.15;
        double decay = rng.nextFloat() * 0.001;
        var model = new Model();
        var order = IntStream.range(0, TRAINING_ROWS).toArray();
        var hash = new Hash();
        int step = 0;
        for (int epoch = 0; epoch < EPOCHS; epoch++) {
            shuffle(order, rng);
            for (int row : order) {
                model.learn(rows, row, startRate / (1 + (double) step / TRAINING_ROWS), decay);
                step++;
            }
            var evaluation = evaluate(model, rows);
            hash.addFloat(evaluation.logLoss);
            hash.add(evaluation.right);
        }
        for (var bin : calibrate(model, rows)) {
            hash.add(bin.rows);
            hash.add(bin.accepted);
            hash.addFloat(bin.predicted);
        }
        for (double weight : model.weights) hash.addFloat(weight);
        return hash.value();
    });
}
