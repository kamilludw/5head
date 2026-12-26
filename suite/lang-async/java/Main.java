import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Semaphore;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int SCREENS = 10_000;
static final int PERMITS = 64;
static final int QUEUE_CAPACITY = 128;
static final int COLLECTORS = 16;
static final int PARTS = 4;

record Report(int screen, int state) {}

/** Closes the queue for one collector. */
static final Report END = new Report(-1, 0);

record Outcome(int screen, int value) {}

static int mix(int a, int b) {
    int x = (a ^ b) * 0x9e3779b1;
    return x ^ x >>> 15;
}

static int step(int state, int word) {
    Thread.yield();
    return mix(state, word);
}

static void probe(int base, int screen, Semaphore permits, BlockingQueue<Report> queue) throws InterruptedException {
    permits.acquire();
    int state = mix(base, screen);
    int steps = 3 + Integer.remainderUnsigned(state, 4);
    for (int n = 0; n < steps; n++) state = step(state, n);
    permits.release();
    queue.put(new Report(screen, state));
}

static int computePart(int state, int part) {
    return step(step(mix(state, part), 0), 1);
}

static List<Outcome> collect(ExecutorService tasks, BlockingQueue<Report> queue) throws InterruptedException, ExecutionException {
    var outcomes = new ArrayList<Outcome>();
    for (var report = queue.take(); report != END; report = queue.take()) {
        int state = report.state;
        var parts = IntStream.range(0, PARTS).mapToObj(part -> tasks.submit(() -> computePart(state, part))).toList();
        int value = state;
        for (var part : parts) value = mix(value, part.get());
        outcomes.add(new Outcome(report.screen, value));
    }
    return outcomes;
}

static int[] computeValues(int base) throws InterruptedException, ExecutionException {
    var permits = new Semaphore(PERMITS);
    var queue = new ArrayBlockingQueue<Report>(QUEUE_CAPACITY);
    var values = new int[SCREENS];
    try (var tasks = Executors.newVirtualThreadPerTaskExecutor()) {
        var collectors = IntStream.range(0, COLLECTORS).mapToObj(_ -> tasks.submit(() -> collect(tasks, queue))).toList();
        var probes = IntStream.range(0, SCREENS).mapToObj(screen -> tasks.submit(() -> {
            probe(base, screen, permits, queue);
            return null;
        })).toList();
        for (var probe : probes) probe.get();
        for (int n = 0; n < COLLECTORS; n++) queue.put(END);
        for (var collector : collectors) {
            for (var outcome : collector.get()) values[outcome.screen] = outcome.value;
        }
    }
    return values;
}

static int iterate(int i) {
    try {
        var hash = new Hash();
        for (int value : computeValues(new Rng(i).next())) hash.add(value);
        return hash.value();
    } catch (InterruptedException | ExecutionException e) {
        throw new IllegalStateException(e);
    }
}

void main(String[] args) throws InterruptedException {
    // One thread for all tasks, as in the other languages. The rounds run on it too, as a virtual thread.
    System.setProperty("jdk.virtualThreadScheduler.parallelism", "1");
    Thread.ofVirtual().start(() -> Bench.run(args, i -> iterate(i))).join();
}
