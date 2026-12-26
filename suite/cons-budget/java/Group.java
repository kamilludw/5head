import java.util.ArrayList;
import java.util.List;
import lib.Maths;
import lib.Pool;
import lib.Screen;

/**
 * The screens of one market and kind of place. Money is counted in units.
 *
 * @param comfortable units that all campaigns can spend before they get in each other's way
 * @param categoryCap most units per category
 */
record Group(int market, double people, double impressionsPerUnit, int comfortable, int categoryCap) {
    static final int MARKETS = Pool.COUNTRIES.size();
    static final int KINDS = 4;
    static final int COUNT = MARKETS * KINDS;

    private static final double CENTS_PER_UNIT = 10_000;
    /** How often each person sees the network in a week. */
    private static final double FREQUENCY = 20;
    private static final double CROWDING = 0.5;

    static List<Group> makeAll(List<Screen> pool) {
        var screens = new int[COUNT];
        var audiences = new long[COUNT];
        var floors = new long[COUNT];
        for (var screen : pool) {
            int kind = Pool.VENUES.indexOf(screen.venue()) % KINDS;
            int g = Pool.COUNTRIES.indexOf(screen.country()) * KINDS + kind;
            screens[g]++;
            audiences[g] += screen.weeklyImpressions();
            floors[g] += screen.floorCents();
        }
        var groups = new ArrayList<Group>(COUNT);
        for (int g = 0; g < COUNT; g++) {
            long price = floors[g] / screens[g];
            double sellableCents = audiences[g] * price / 1000.0;
            groups.add(new Group(
                    g / KINDS, audiences[g] / FREQUENCY, CENTS_PER_UNIT / price * 1000,
                    (int) (sellableCents / 4 / CENTS_PER_UNIT), (int) (sellableCents * 12 / 100 / CENTS_PER_UNIT)));
        }
        return groups;
    }

    /** What the units are worth to a campaign. */
    double valueOf(double valuePerThousand, int units) {
        double reached = people * (1 - Maths.exp(-(units * impressionsPerUnit) / people));
        return valuePerThousand * reached / 1000;
    }

    double crowding(int units) {
        double excess = Math.max(units - comfortable, 0);
        return CROWDING * excess * excess;
    }
}
