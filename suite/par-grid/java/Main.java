import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int WIDTH = 1_280;
static final int HEIGHT = 1_024;
static final int STEPS = 40;
static final int THREADS = 4;
static final int PLATES = 64;
static final int LARGEST_PLATE = 80;
static final double AMBIENT = 20;
static final int SAMPLE_EVERY = 101;

double[] from = new double[WIDTH * HEIGHT];
double[] to = new double[WIDTH * HEIGHT];

/** A rectangle that starts out hotter than the rest. */
record Plate(int left, int top, int width, int height, double temperature) {
    static Plate draw(Rng rng) {
        return new Plate(
                rng.below(WIDTH - LARGEST_PLATE), rng.below(HEIGHT - LARGEST_PLATE), 20 + rng.below(60), 20 + rng.below(60),
                40 + 50 * rng.nextFloat());
    }
}

interface BandWork {
    void run(int firstRow, int endRow);
}

/** Runs the work on 4 threads, each with a quarter of the rows, and waits for all of them. */
static void inBands(Executor threads, BandWork work) {
    var bands = IntStream.range(0, THREADS)
            .mapToObj(t -> CompletableFuture.runAsync(() -> work.run(t * HEIGHT / THREADS, (t + 1) * HEIGHT / THREADS), threads));
    CompletableFuture.allOf(bands.toArray(CompletableFuture<?>[]::new)).join();
}

static void start(double[] grid, List<Plate> plates, int firstRow, int endRow) {
    Arrays.fill(grid, firstRow * WIDTH, endRow * WIDTH, AMBIENT);
    for (var plate : plates) {
        for (int y = Math.max(plate.top, firstRow); y < Math.min(plate.top + plate.height, endRow); y++) {
            int left = y * WIDTH + plate.left;
            Arrays.fill(grid, left, left + plate.width, plate.temperature);
        }
    }
}

static void step(double[] from, double[] to, double[] conductivity, int firstRow, int endRow) {
    for (int y = firstRow; y < endRow; y++) {
        int first = y * WIDTH;
        int last = first + WIDTH - 1;
        if (y == 0 || y == HEIGHT - 1) {
            System.arraycopy(from, first, to, first, WIDTH);
            continue;
        }
        to[first] = from[first];
        to[last] = from[last];
        for (int cell = first + 1; cell < last; cell++) {
            double heat = from[cell];
            double neighbours = from[cell - WIDTH] + from[cell + WIDTH] + from[cell - 1] + from[cell + 1];
            to[cell] = heat + conductivity[cell] * (neighbours - 4 * heat);
        }
    }
}

static void sumRows(double[] grid, double[] sums, int firstRow, int endRow) {
    for (int y = firstRow; y < endRow; y++) {
        double sum = 0;
        for (int cell = y * WIDTH; cell < (y + 1) * WIDTH; cell++) sum += grid[cell];
        sums[y] = sum;
    }
}

void main(String[] args) {
    var setup = new Rng(1);
    var conductivity = new double[WIDTH * HEIGHT];
    for (int cell = 0; cell < conductivity.length; cell++) conductivity[cell] = 0.05 + 0.2 * setup.nextFloat();
    var rowSums = new double[HEIGHT];

    try (var threads = Executors.newFixedThreadPool(THREADS)) {
        Bench.run(args, i -> {
            var rng = new Rng(i);
            var plates = Stream.generate(() -> Plate.draw(rng)).limit(PLATES).toList();
            inBands(threads, (firstRow, endRow) -> start(from, plates, firstRow, endRow));
            for (int step = 0; step < STEPS; step++) {
                inBands(threads, (firstRow, endRow) -> step(from, to, conductivity, firstRow, endRow));
                var next = to;
                to = from;
                from = next;
            }
            inBands(threads, (firstRow, endRow) -> sumRows(from, rowSums, firstRow, endRow));

            var hash = new Hash();
            for (double sum : rowSums) hash.addFloat(sum);
            for (int cell = 0; cell < from.length; cell += SAMPLE_EVERY) hash.addFloat(from[cell]);
            return hash.value();
        });
    }
}
