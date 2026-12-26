import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Predicate;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;

static final int ROWS = 500_000;
static final int SCREENS = 20_000;
static final int CAMPAIGNS = 1500;
static final int DAYS = 90;
static final int TOP = 10;
static final int MIN_GROUP_ROWS = 5;
static final List<String> SEASONS = List.of("spring", "summer", "autumn", "winter");
static final List<String> PRODUCTS = List.of("coffee", "shoes", "phone", "car", "bank", "travel", "juice", "games", "books", "music", "pizza", "garden");
static final List<String> WORDS = Stream.concat(SEASONS.stream(), PRODUCTS.stream()).toList();
static final int[] SECONDS = {5, 10, 15, 20, 30};

/** Text with a dictionary: a code is a place in the list of distinct values. */
static final class TextColumn {
    final List<String> values = new ArrayList<>();
    final short[] codes = new short[ROWS];
    private final Map<String, Short> codeOf = new HashMap<>();

    void set(int row, String value) {
        codes[row] = codeOf.computeIfAbsent(value, _ -> {
            values.add(value);
            return (short) (values.size() - 1);
        });
    }
}

record Campaign(String name, String advertiser) {
    static Campaign draw(Rng rng, int number) {
        return new Campaign(SEASONS.get(rng.below(4)) + " " + PRODUCTS.get(rng.below(12)) + " " + number, "advertiser " + rng.below(200));
    }
}

static final class Plays {
    final int[] day = new int[ROWS];
    final int[] hour = new int[ROWS];
    final int[] seconds = new int[ROWS];
    final int[] impressions = new int[ROWS];
    final int[] cents = new int[ROWS];
    final TextColumn country = new TextColumn();
    final TextColumn city = new TextColumn();
    final TextColumn venue = new TextColumn();
    final TextColumn format = new TextColumn();
    final TextColumn campaign = new TextColumn();
    final TextColumn advertiser = new TextColumn();

    Plays() {
        var campaignRng = new Rng(6);
        var campaigns = new ArrayList<Campaign>(CAMPAIGNS);
        for (int c = 0; c < CAMPAIGNS; c++) campaigns.add(Campaign.draw(campaignRng, c));

        var pool = Pool.make(SCREENS, 5);
        var rng = new Rng(7);
        for (int row = 0; row < ROWS; row++) {
            double u = rng.nextFloat();
            var screen = pool.get((int) (u * u * SCREENS));
            double v = rng.nextFloat();
            var play = campaigns.get((int) (v * v * CAMPAIGNS));
            day[row] = row * DAYS / ROWS;
            hour[row] = screen.openHour() + rng.below(screen.closeHour() - screen.openHour());
            seconds[row] = SECONDS[rng.below(5)];
            impressions[row] = 1 + screen.weeklyImpressions() * (50 + rng.below(100)) / 10_000;
            cents[row] = 1 + screen.floorCents() * (100 + rng.below(200)) / 1000;
            country.set(row, screen.country());
            city.set(row, screen.city());
            venue.set(row, screen.venue());
            format.set(row, screen.width() + "x" + screen.height());
            campaign.set(row, play.name);
            advertiser.set(row, play.advertiser);
        }
    }
}

sealed interface Filter {
    /** Moves those of the first {@code count} rows that match to the front, and returns how many there are. */
    int narrow(int[] rows, int count);
}

record RangeFilter(int[] column, int min, int max) implements Filter {
    @Override
    public int narrow(int[] rows, int count) {
        int kept = 0;
        for (int n = 0; n < count; n++) {
            int value = column[rows[n]];
            if (value >= min && value <= max) rows[kept++] = rows[n];
        }
        return kept;
    }
}

record TextFilter(TextColumn column, Predicate<String> isMatch) implements Filter {
    @Override
    public int narrow(int[] rows, int count) {
        var matches = new boolean[column.values.size()];
        for (int code = 0; code < matches.length; code++) matches[code] = isMatch.test(column.values.get(code));
        int kept = 0;
        for (int n = 0; n < count; n++) {
            if (matches[column.codes[rows[n]]]) rows[kept++] = rows[n];
        }
        return kept;
    }

    static TextFilter draw(Rng rng, Plays plays) {
        if (rng.below(2) == 0) {
            int count = 3 + rng.below(4);
            var countries = new ArrayList<String>(count);
            for (int c = 0; c < count; c++) countries.add(Pool.COUNTRIES.get(rng.below(12)));
            return new TextFilter(plays.country, countries::contains);
        }
        var word = WORDS.get(rng.below(16));
        return new TextFilter(plays.campaign, name -> name.contains(word));
    }
}

enum Ranking { TOTAL, AVERAGE, ROWS }

record Group(String labelA, String labelB, int rows, long total, double average) {
    double valueBy(Ranking ranking) {
        return switch (ranking) {
            case TOTAL -> total;
            case AVERAGE -> average;
            case ROWS -> rows;
        };
    }
}

record Report(int selected, int groups, List<Group> top) {}

record Query(List<Filter> filters, TextColumn a, TextColumn b, int[] measure, Ranking ranking) {
    static Query draw(Rng rng, Plays plays) {
        int hour = rng.below(16);
        var hours = new RangeFilter(plays.hour, hour, hour + 4 + rng.below(8));
        int day = rng.below(60);
        var days = new RangeFilter(plays.day, day, day + 14 + rng.below(28));
        var filters = new ArrayList<Filter>(List.of(hours, days, TextFilter.draw(rng, plays)));
        Collections.rotate(filters, -rng.below(3));
        var columns = List.of(plays.country, plays.city, plays.venue, plays.format, plays.campaign, plays.advertiser);
        int a = rng.below(6);
        int b = (a + 1 + rng.below(5)) % 6;
        var measures = List.of(plays.cents, plays.impressions, plays.seconds);
        return new Query(filters, columns.get(a), columns.get(b), measures.get(rng.below(3)), Ranking.values()[rng.below(3)]);
    }

    Report run() {
        var selected = IntStream.range(0, ROWS).toArray();
        int count = selected.length;
        for (var filter : filters) count = filter.narrow(selected, count);

        int sizeB = b.values.size();
        var rows = new int[a.values.size() * sizeB];
        var totals = new long[rows.length];
        for (int n = 0; n < count; n++) {
            int row = selected[n];
            int g = a.codes[row] * sizeB + b.codes[row];
            rows[g]++;
            totals[g] += measure[row];
        }

        int groups = 0;
        var top = new ArrayList<Group>();
        for (int g = 0; g < rows.length; g++) {
            if (rows[g] == 0) continue;
            groups++;
            if (rows[g] < MIN_GROUP_ROWS) continue;
            var group = new Group(a.values.get(g / sizeB), b.values.get(g % sizeB), rows[g], totals[g], (double) totals[g] / rows[g]);
            int at = top.size();
            while (at > 0 && top.get(at - 1).valueBy(ranking) < group.valueBy(ranking)) at--;
            if (at == TOP) continue;
            top.add(at, group);
            if (top.size() > TOP) top.removeLast();
        }
        return new Report(count, groups, top);
    }
}

void main(String[] args) {
    var plays = new Plays();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < 10; n++) {
            var report = Query.draw(rng, plays).run();
            hash.add(report.selected);
            hash.add(report.groups);
            for (var group : report.top) {
                hash.addString(group.labelA);
                hash.addString(group.labelB);
                hash.add(group.rows);
                hash.add((int) group.total);
                hash.addFloat(group.average);
            }
        }
        return hash.value();
    });
}
