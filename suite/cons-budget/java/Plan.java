import java.util.List;
import java.util.function.IntPredicate;
import lib.Hash;
import lib.Maths;
import lib.Rng;

/** Units per campaign and group, with the totals that the limits and penalties need. */
final class Plan {
    private static final int MOVES = 320_000;
    private static final double HOTTEST = 30;
    private static final double COLDEST = 0.05;
    /** The exponential of less than this is as good as never. */
    private static final double HOPELESS = -30;
    private static final int NONE = -1;

    /** @param kept the number of moves kept */
    record Annealed(double score, int kept) {}

    private final List<Campaign> campaigns;
    private final List<Group> groups;
    private final int[][] units;
    private final int[] spent;
    private final int[] byGroup;
    private final int[][] byCategory;
    private final int[][] byMarket;

    Plan(List<Campaign> campaigns, List<Group> groups) {
        this.campaigns = campaigns;
        this.groups = groups;
        units = new int[campaigns.size()][groups.size()];
        spent = new int[campaigns.size()];
        byGroup = new int[groups.size()];
        byCategory = new int[Campaign.CATEGORIES][groups.size()];
        byMarket = new int[campaigns.size()][Group.MARKETS];
    }

    private int budgetLeft(int c) {
        return campaigns.get(c).budget() - spent[c];
    }

    private int roomInCategory(int c, int g) {
        return groups.get(g).categoryCap() - byCategory[campaigns.get(c).category()][g];
    }

    /** Units beyond the campaign's minimum in the market; negative if some are missing. */
    private int surplus(int c, int market) {
        return byMarket[c][market] - campaigns.get(c).minimums()[market];
    }

    /** What the score would gain from {@code delta} more units. */
    private double gain(int c, int g, int delta) {
        var campaign = campaigns.get(c);
        var group = groups.get(g);
        double value = campaign.values()[g];
        int market = group.market();
        int inMarket = byMarket[c][market];
        return group.valueOf(value, units[c][g] + delta) - group.valueOf(value, units[c][g])
                - (group.crowding(byGroup[g] + delta) - group.crowding(byGroup[g]))
                - (campaign.marketPenalty(market, inMarket + delta) - campaign.marketPenalty(market, inMarket));
    }

    private void add(int c, int g, int delta) {
        units[c][g] += delta;
        spent[c] += delta;
        byGroup[g] += delta;
        byCategory[campaigns.get(c).category()][g] += delta;
        byMarket[c][groups.get(g).market()] += delta;
    }

    double score() {
        double score = 0;
        for (int c = 0; c < campaigns.size(); c++) {
            var campaign = campaigns.get(c);
            for (int g = 0; g < groups.size(); g++) score += groups.get(g).valueOf(campaign.values()[g], units[c][g]);
            for (int market = 0; market < Group.MARKETS; market++) score -= campaign.marketPenalty(market, byMarket[c][market]);
        }
        for (int g = 0; g < groups.size(); g++) score -= groups.get(g).crowding(byGroup[g]);
        return score;
    }

    Annealed anneal(Rng rng) {
        double cooling = Maths.exp(Maths.ln(COLDEST / HOTTEST) / MOVES);
        double score = score();
        int kept = 0;
        double temperature = HOTTEST;
        for (int move = 0; move < MOVES; move++) {
            temperature *= cooling;
            int c = rng.below(campaigns.size());
            int a = rng.below(groups.size());
            int b = rng.below(groups.size());
            int count = 1 + rng.below(4);
            int kind = rng.below(4);
            boolean takes = kind != 1;
            boolean adds = kind != 0;
            if (takes && units[c][a] < count || adds && roomInCategory(c, b) < count) continue;
            if (takes && adds && a == b || !takes && budgetLeft(c) < count) continue;

            double change = 0;
            if (takes) {
                change += gain(c, a, -count);
                add(c, a, -count);
            }
            if (adds) {
                change += gain(c, b, count);
                add(c, b, count);
            }
            if (change >= 0 || change / temperature > HOPELESS && rng.nextFloat() < Maths.exp(change / temperature)) {
                score += change;
                kept++;
                continue;
            }
            if (takes) add(c, a, count);
            if (adds) add(c, b, -count);
        }
        return new Annealed(score, kept);
    }

    /** Moves single units until every campaign has its minimums, or cannot; returns how many it moved. */
    int repair() {
        int moved = 0;
        for (int c = 0; c < campaigns.size(); c++) {
            for (int market = 0; market < Group.MARKETS; market++) {
                while (surplus(c, market) < 0 && moveInto(c, market)) moved++;
            }
        }
        return moved;
    }

    /** Gives the campaign one more unit in the market; false if there is no room or nothing to spare. */
    private boolean moveInto(int c, int market) {
        int to = bestGroup(c, 1, g -> groups.get(g).market() == market && roomInCategory(c, g) > 0);
        if (to == NONE) return false;
        if (budgetLeft(c) == 0) {
            int from = bestGroup(c, -1, g -> {
                int other = groups.get(g).market();
                return other != market && units[c][g] > 0 && surplus(c, other) > 0;
            });
            if (from == NONE) return false;
            add(c, from, -1);
        }
        add(c, to, 1);
        return true;
    }

    /** The group among those allowed where {@code delta} more units gain most, the first of equals; or {@code NONE}. */
    private int bestGroup(int c, int delta, IntPredicate isAllowed) {
        int best = NONE;
        double bestGain = Double.NEGATIVE_INFINITY;
        for (int g = 0; g < groups.size(); g++) {
            if (!isAllowed.test(g)) continue;
            double gain = gain(c, g, delta);
            if (gain > bestGain) {
                best = g;
                bestGain = gain;
            }
        }
        return best;
    }

    /** Units that the minimums still lack. */
    int countMissing() {
        int missing = 0;
        for (int c = 0; c < campaigns.size(); c++) {
            for (int market = 0; market < Group.MARKETS; market++) missing += Math.max(-surplus(c, market), 0);
        }
        return missing;
    }

    void addUnitsTo(Hash hash) {
        for (int[] row : units) {
            for (int n : row) hash.add(n);
        }
    }
}
