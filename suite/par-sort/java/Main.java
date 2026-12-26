import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int RECORDS = 240_000;
static final int THREADS = 4;
static final int BLOCK = 40_000;

static final Comparator<PlayRecord> DEAREST_FIRST =
        Comparator.comparingInt(PlayRecord::priceCents).reversed().thenComparingInt(PlayRecord::playedAt).thenComparingInt(PlayRecord::id);

record PlayRecord(int id, String screen, String campaign, int priceCents, int impressions, int playedAt) {}

static final class Totals {
    int plays;
    int impressions;
    int revenueCents;

    void add(int morePlays, int moreImpressions, int moreRevenueCents) {
        plays += morePlays;
        impressions += moreImpressions;
        revenueCents += moreRevenueCents;
    }
}

record SortedBlock(List<PlayRecord> records, Map<String, Totals> totals) {}

static List<PlayRecord> makeRecords(Rng rng) {
    var records = new ArrayList<PlayRecord>(RECORDS);
    for (int id = 1; id <= RECORDS; id++) {
        var screen = "SCR-%06d".formatted(rng.below(20_000));
        double u = rng.nextFloat();
        // Arguments are evaluated from left to right, which is the order of the draws.
        records.add(new PlayRecord(
                id, screen, "cmp-%03d".formatted((int) (u * u * 500)), 50 + rng.below(2000), 1 + rng.below(400), 1_790_000_000 + rng.below(604_800)));
    }
    return records;
}

static SortedBlock sortBlock(List<PlayRecord> block) {
    var records = new ArrayList<>(block);
    records.sort(DEAREST_FIRST);
    var totals = new HashMap<String, Totals>();
    for (var record : records) totals.computeIfAbsent(record.campaign, _ -> new Totals()).add(1, record.impressions, record.priceCents);
    return new SortedBlock(records, totals);
}

static List<PlayRecord> merge(List<SortedBlock> blocks) {
    var merged = new ArrayList<PlayRecord>();
    var positions = new int[blocks.size()];
    while (true) {
        PlayRecord first = null;
        int from = 0;
        for (int b = 0; b < positions.length; b++) {
            var records = blocks.get(b).records;
            if (positions[b] == records.size()) continue;
            var head = records.get(positions[b]);
            if (first != null && DEAREST_FIRST.compare(head, first) > 0) continue;
            first = head;
            from = b;
        }
        if (first == null) return merged;
        merged.add(first);
        positions[from]++;
    }
}

void main(String[] args) {
    var records = makeRecords(new Rng(1));

    try (var threads = Executors.newFixedThreadPool(THREADS)) {
        Bench.run(args, i -> {
            int start = new Rng(i).below(RECORDS - THREADS * BLOCK + 1);
            var sorting = IntStream.range(0, THREADS)
                    .map(t -> start + t * BLOCK)
                    .mapToObj(from -> CompletableFuture.supplyAsync(() -> sortBlock(records.subList(from, from + BLOCK)), threads))
                    .toList();
            var blocks = sorting.stream().map(CompletableFuture::join).toList();
            var merged = merge(blocks);
            var totals = new HashMap<String, Totals>();
            for (var block : blocks) {
                block.totals.forEach((campaign, sum) ->
                        totals.computeIfAbsent(campaign, _ -> new Totals()).add(sum.plays, sum.impressions, sum.revenueCents));
            }

            var hash = new Hash();
            for (var record : merged) hash.add(record.id);
            for (var record : merged.subList(0, 1000)) {
                hash.addString(record.screen);
                hash.addString(record.campaign);
            }
            new TreeMap<>(totals).forEach((campaign, sum) -> {
                hash.addString(campaign);
                hash.add(sum.plays);
                hash.add(sum.impressions);
                hash.add(sum.revenueCents);
            });
            return hash.value();
        });
    }
}
