import java.util.ArrayList;
import java.util.List;
import java.util.function.ToDoubleFunction;
import lib.Rng;

/** Maximise the objective over variables of at least 0. */
record Programme(double[] objective, List<Constraint> constraints) {
    static final int SCREENS = 24;
    private static final int CAMPAIGNS = 10;
    /** The first screens are at stations. */
    private static final int STATIONS = 8;

    enum Relation { AT_MOST, AT_LEAST, EQUAL }

    /** A sum of variables times coefficients, compared with a limit of at least 0. */
    record Constraint(double[] coefficients, Relation relation, double limit) {}

    private record Pair(int campaign, int screen, double attention, double price) {}

    private record Campaign(double goal, double stationShare, double budgetFactor) {}

    static Programme draw(Rng rng) {
        var capacities = new double[SCREENS];
        for (int s = 0; s < SCREENS; s++) capacities[s] = 20 + 60 * rng.nextFloat();
        var campaigns = new ArrayList<Campaign>();
        var pairs = new ArrayList<Pair>();
        for (int c = 0; c < CAMPAIGNS; c++) {
            campaigns.add(new Campaign(30 + 90 * rng.nextFloat(), 0.1 + 0.3 * rng.nextFloat(), 0.8 + 0.3 * rng.nextFloat()));
            for (int s = 0; s < SCREENS; s++) {
                if (rng.below(100) < 45) pairs.add(new Pair(c, s, 1 + 9 * rng.nextFloat(), 2 + 8 * rng.nextFloat()));
            }
        }

        var constraints = new ArrayList<Constraint>();
        for (int s = 0; s < SCREENS; s++) {
            int screen = s;
            constraints.add(new Constraint(sumOver(pairs, pair -> pair.screen() == screen ? 1 : 0), Relation.AT_MOST, capacities[s]));
        }
        for (int c = 0; c < CAMPAIGNS; c++) {
            int own = c;
            var campaign = campaigns.get(c);
            double goal = campaign.goal();
            double priceSum = 0;
            int count = 0;
            for (var pair : pairs) {
                if (pair.campaign() != c) continue;
                priceSum += pair.price();
                count++;
            }
            constraints.add(new Constraint(sumOver(pairs, pair -> pair.campaign() == own ? 1 : 0), Relation.EQUAL, goal));
            constraints.add(new Constraint(
                    sumOver(pairs, pair -> pair.campaign() == own && pair.screen() < STATIONS ? 1 : 0),
                    Relation.AT_LEAST, campaign.stationShare() * goal));
            constraints.add(new Constraint(
                    sumOver(pairs, pair -> pair.campaign() == own ? pair.price() : 0),
                    Relation.AT_MOST, campaign.budgetFactor() * goal * priceSum / Math.max(count, 1)));
        }
        return new Programme(sumOver(pairs, Pair::attention), constraints);
    }

    private static double[] sumOver(List<Pair> pairs, ToDoubleFunction<Pair> coefficient) {
        return pairs.stream().mapToDouble(coefficient).toArray();
    }
}
