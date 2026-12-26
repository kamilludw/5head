import java.util.List;
import java.util.TreeMap;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;

static final int SCREENS = 5000;
static final int ROUND_BLOCKS = 240;
static final int ENRICHERS = 2;
static final int THREADS = ENRICHERS + 2;
static final int QUEUE = 4;

/** Every stage knows how many batches to expect, so the queues need no end marker. */
static Totals runPipeline(ExecutorService threads, List<String> log, Tables tables, int firstBlock) {
    var parsed = Stream.generate(() -> new ArrayBlockingQueue<Batch<Play>>(QUEUE)).limit(ENRICHERS).toList();
    var enriched = new ArrayBlockingQueue<Batch<EnrichedPlay>>(QUEUE);

    threads.submit(() -> {
        for (int n = 0; n < ROUND_BLOCKS; n++) parsed.get(n % ENRICHERS).put(Play.parseBlock(log.get(firstBlock + n), firstBlock + n));
        return null;
    });
    for (var plays : parsed) {
        threads.submit(() -> {
            for (int n = 0; n < ROUND_BLOCKS / ENRICHERS; n++) enriched.put(tables.enrich(plays.take()));
            return null;
        });
    }
    var aggregating = threads.submit(() -> {
        var totals = new Totals();
        for (int n = 0; n < ROUND_BLOCKS; n++) totals.add(enriched.take());
        return totals;
    });
    try {
        return aggregating.get();
    } catch (InterruptedException | ExecutionException e) {
        throw new IllegalStateException(e);
    }
}

void main(String[] args) {
    var screens = Pool.make(SCREENS, 1);
    var log = Log.make(screens);
    var tables = new Tables(screens);

    try (var threads = Executors.newFixedThreadPool(THREADS)) {
        Bench.run(args, i -> {
            int firstBlock = new Rng(i).below(Log.BLOCKS - ROUND_BLOCKS + 1);
            var totals = runPipeline(threads, log, tables, firstBlock);

            var hash = new Hash();
            hash.add(totals.rejects.unreadable());
            hash.add(totals.rejects.forged());
            hash.add(totals.rejects.unknown());
            new TreeMap<>(totals.places).forEach((key, place) -> {
                hash.addString(key);
                hash.add(place.plays);
                hash.add(place.qualified);
                hash.add(place.impressions);
                hash.add(place.revenueCents);
            });
            new TreeMap<>(totals.campaigns).forEach((name, campaign) -> {
                hash.addString(name);
                hash.addString(campaign.advertiser);
                hash.add(campaign.plays);
                hash.add(campaign.revenueCents);
                hash.add(campaign.screens.size());
                hash.add(campaign.last.id());
                hash.addString(campaign.last.screen());
            });
            return hash.value();
        });
    }
}
