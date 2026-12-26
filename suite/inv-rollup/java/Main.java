import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final List<String> BLOCKS = List.of("00-04", "04-08", "08-12", "12-16", "16-20", "20-24");
static final int BLOCK_HOURS = 4;
static final int COMBINATIONS = 16;

/** One screen in one block of hours. */
record Cell(String country, String venue, String size, String block, int floorCents, long impressions) {
    static Stream<Cell> of(Screen screen) {
        var hourly = screen.hourlyImpressions();
        var totals = new long[BLOCKS.size()];
        for (int hour = 0; hour < hourly.length; hour++) totals[hour % 24 / BLOCK_HOURS] += hourly[hour];
        return IntStream.range(0, totals.length)
                .filter(n -> totals[n] > 0)
                .mapToObj(n -> new Cell(screen.country(), screen.venue(), screen.width() + "x" + screen.height(), BLOCKS.get(n), screen.floorCents(), totals[n]));
    }

    /** The group the cell belongs to in the combination {@code mask}. */
    String key(int mask) {
        return String.join(
                "|",
                (mask & 8) != 0 ? country : "*",
                (mask & 4) != 0 ? venue : "*",
                (mask & 2) != 0 ? size : "*",
                (mask & 1) != 0 ? block : "*");
    }
}

record Sale(Cell cell, long sold, long revenueCents) {}

static final class Group {
    int cells;
    long impressions;
    long sold;
    long revenueCents;
    int highestFloor;

    void add(Sale sale) {
        cells++;
        impressions += sale.cell().impressions();
        sold += sale.sold();
        revenueCents += sale.revenueCents();
        highestFloor = Math.max(highestFloor, sale.cell().floorCents());
    }
}

record Line(String key, Group group, double fill, double perThousand, double runningShare) {}

static final Comparator<Map.Entry<String, Group>> BY_REVENUE =
        Comparator.comparingLong((Map.Entry<String, Group> entry) -> -entry.getValue().revenueCents).thenComparing(Map.Entry.comparingByKey());

static List<Sale> sell(Rng rng, List<Cell> cells) {
    int maxFloor = 800 + rng.below(1200);
    int busy = 20 + rng.below(60);
    var sales = new ArrayList<Sale>();
    for (var cell : cells) {
        if (cell.floorCents() > maxFloor) continue;
        int share = Math.min(busy + rng.below(41), 100);
        long sold = cell.impressions() * share / 100;
        sales.add(new Sale(cell, sold, sold * cell.floorCents() / 1000));
    }
    return sales;
}

/** One map of groups per combination. */
static List<Map<String, Group>> rollUp(List<Sale> sales) {
    var cube = new ArrayList<Map<String, Group>>();
    for (int mask = 0; mask < COMBINATIONS; mask++) cube.add(new HashMap<>());
    for (var sale : sales) {
        for (int mask = 0; mask < COMBINATIONS; mask++) {
            cube.get(mask).computeIfAbsent(sale.cell().key(mask), _ -> new Group()).add(sale);
        }
    }
    return cube;
}

static double ratio(long part, long whole) {
    return whole == 0 ? 0 : (double) part / whole;
}

static List<Line> report(List<Map<String, Group>> cube) {
    var lines = new ArrayList<Line>();
    for (var groups : cube) {
        long total = groups.values().stream().mapToLong(group -> group.revenueCents).sum();
        long running = 0;
        for (var entry : groups.entrySet().stream().sorted(BY_REVENUE).toList()) {
            var group = entry.getValue();
            running += group.revenueCents;
            lines.add(new Line(
                    entry.getKey(), group, ratio(group.sold, group.impressions), ratio(group.revenueCents * 1000, group.sold), ratio(running, total)));
        }
    }
    return lines;
}

void main(String[] args) {
    var cells = Pool.make(8000, 9).stream().flatMap(Cell::of).toList();

    Bench.run(args, i -> {
        var lines = report(rollUp(sell(new Rng(i), cells)));
        var hash = new Hash();
        hash.add(lines.size());
        for (var line : lines) {
            var group = line.group();
            hash.addString(line.key());
            hash.add(group.cells);
            hash.add((int) group.impressions);
            hash.add((int) group.sold);
            hash.add((int) group.revenueCents);
            hash.add(group.highestFloor);
            hash.addFloat(line.fill());
            hash.addFloat(line.perThousand());
            hash.addFloat(line.runningShare());
        }
        return hash.value();
    });
}
