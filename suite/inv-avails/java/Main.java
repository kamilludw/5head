import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int SCREENS = 3000;
static final int DAYS = 42;
static final int HOURS = DAYS * 24;
static final int WEEK = 168;
static final int EVENTS = 3000;

/** Bit 0 is Monday. */
static final int[] WEEKDAYS = {0b111_1111, 0b111_1111, 0b001_1111, 0b110_0000};
static final List<Hours> DAYPARTS = List.of(new Hours(6, 10), new Hours(10, 16), new Hours(16, 20), new Hours(20, 24), new Hours(6, 20), new Hours(0, 24));

/** Hours of a day, {@code to} exclusive. */
record Hours(int from, int to) {}

record Request(int[] screens, int[] days, Hours daypart, int share) {}

record Conflict(int screen, int hour) {}

record Availability(int lowestFree, long freeImpressions, int freeScreens) {}

/** @param expected impressions, one row of a week per screen */
record Inventory(List<Screen> pool, int[] expected, List<int[]> byCountry) {
    static Inventory make() {
        var pool = Pool.make(SCREENS, 5);
        int[] expected = pool.stream().flatMapToInt(screen -> Arrays.stream(screen.hourlyImpressions())).toArray();
        var byCountry = Pool.COUNTRIES.stream()
                .map(country -> IntStream.range(0, SCREENS).filter(i -> pool.get(i).country().equals(country)).toArray())
                .toList();
        return new Inventory(pool, expected, byCountry);
    }

    /** The hours of the daypart in which the screen is open; may be none. */
    Hours openHours(int screen, Hours daypart) {
        var s = pool.get(screen);
        return new Hours(Math.max(daypart.from(), s.openHour()), Math.min(daypart.to(), s.closeHour()));
    }

    Request drawRequest(Rng rng) {
        int[] candidates = byCountry.get(rng.below(12));
        int count = Math.min(20 + rng.below(100), candidates.length);
        int first = rng.below(candidates.length - count + 1);
        int firstDay = rng.below(DAYS);
        int dayCount = 1 + rng.below(Math.min(28, DAYS - firstDay));
        int weekdays = WEEKDAYS[rng.below(4)];
        int[] days = IntStream.range(firstDay, firstDay + dayCount).filter(day -> (weekdays >> day % 7 & 1) == 1).toArray();
        return new Request(Arrays.copyOfRange(candidates, first, first + count), days, DAYPARTS.get(rng.below(6)), 5 * (1 + rng.below(8)));
    }
}

static final class Calendar {
    private final Inventory inventory;
    /** Percent, one row of {@code HOURS} per screen. */
    private final byte[] free = new byte[SCREENS * HOURS];

    Calendar(Inventory inventory) {
        this.inventory = inventory;
        Arrays.fill(free, (byte) 100);
    }

    /** All or nothing: returns what is in the way, or null if it is placed. */
    Conflict hold(Request request) {
        var conflict = findConflict(request);
        if (conflict == null) change(request, -request.share());
        return conflict;
    }

    void release(Request request) {
        change(request, request.share());
    }

    Availability query(Request request) {
        int lowestFree = 100;
        long weighted = 0;
        int freeScreens = 0;
        for (int screen : request.screens()) {
            var hours = inventory.openHours(screen, request.daypart());
            int lowest = 100;
            for (int day : request.days()) {
                int row = screen * HOURS + day * 24;
                int weekRow = screen * WEEK + day % 7 * 24;
                for (int hour = hours.from(); hour < hours.to(); hour++) {
                    int share = free[row + hour];
                    lowest = Math.min(lowest, share);
                    weighted += (long) inventory.expected()[weekRow + hour] * share;
                }
            }
            lowestFree = Math.min(lowestFree, lowest);
            if (lowest >= request.share()) freeScreens++;
        }
        return new Availability(lowestFree, weighted / 100, freeScreens);
    }

    int[] freeByScreen() {
        var sums = new int[SCREENS];
        for (int i = 0; i < free.length; i++) sums[i / HOURS] += free[i];
        return sums;
    }

    private Conflict findConflict(Request request) {
        for (int screen : request.screens()) {
            var hours = inventory.openHours(screen, request.daypart());
            for (int day : request.days()) {
                int row = screen * HOURS + day * 24;
                for (int hour = hours.from(); hour < hours.to(); hour++) {
                    if (free[row + hour] < request.share()) return new Conflict(screen, day * 24 + hour);
                }
            }
        }
        return null;
    }

    private void change(Request request, int difference) {
        for (int screen : request.screens()) {
            var hours = inventory.openHours(screen, request.daypart());
            for (int day : request.days()) {
                int row = screen * HOURS + day * 24;
                for (int hour = hours.from(); hour < hours.to(); hour++) free[row + hour] += (byte) difference;
            }
        }
    }
}

void main(String[] args) {
    var inventory = Inventory.make();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        var calendar = new Calendar(inventory);
        var holds = new ArrayList<Request>();
        for (int n = 0; n < EVENTS; n++) {
            int event = rng.below(10);
            if (event < 5) {
                var request = inventory.drawRequest(rng);
                var conflict = calendar.hold(request);
                if (conflict == null) {
                    holds.add(request);
                    hash.add(0);
                } else {
                    hash.add(1);
                    hash.add(conflict.screen());
                    hash.add(conflict.hour());
                }
            } else if (event < 7) {
                if (holds.isEmpty()) continue;
                int at = rng.below(holds.size());
                calendar.release(holds.get(at));
                var last = holds.removeLast();
                if (at < holds.size()) holds.set(at, last);
                hash.add(at);
            } else {
                var answer = calendar.query(inventory.drawRequest(rng));
                hash.add(answer.lowestFree());
                hash.add((int) answer.freeImpressions());
                hash.add((int) (answer.freeImpressions() >>> 32));
                hash.add(answer.freeScreens());
            }
        }
        hash.add(holds.size());
        for (int free : calendar.freeByScreen()) hash.add(free);
        return hash.value();
    });
}
