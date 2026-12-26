import lib.Rng;

/**
 * @param marketLimit units it can spend in one market without a penalty
 * @param values value of a thousand people, by group
 * @param minimums least units, by market
 */
record Campaign(int category, int budget, int marketLimit, double[] values, int[] minimums) {
    static final int CATEGORIES = 6;

    /** What people outside its home markets are worth, against 1 at home. */
    private static final double ABROAD = 0.25;
    private static final double CONCENTRATION = 0.2;
    private static final double MISSING = 6;

    static Campaign draw(Rng rng) {
        int category = rng.below(CATEGORIES);
        int budget = 40 + rng.below(120);
        var kindValues = new double[Group.KINDS];
        for (int kind = 0; kind < kindValues.length; kind++) kindValues[kind] = 0.5 + rng.nextFloat();
        var marketValues = new double[Group.MARKETS];
        for (int market = 0; market < marketValues.length; market++) marketValues[market] = rng.below(3) == 0 ? 1 : ABROAD;
        var values = new double[Group.COUNT];
        for (int g = 0; g < values.length; g++) values[g] = kindValues[g % Group.KINDS] * marketValues[g / Group.KINDS];
        var minimums = new int[Group.MARKETS];
        for (int n = 0; n < 3; n++) {
            int market = rng.below(minimums.length);
            minimums[market] = budget * (5 + rng.below(10)) / 100;
        }
        return new Campaign(category, budget, budget / 4, values, minimums);
    }

    double marketPenalty(int market, int units) {
        double excess = Math.max(units - marketLimit, 0);
        double missing = Math.max(minimums[market] - units, 0);
        return CONCENTRATION * excess * excess + MISSING * missing;
    }
}
