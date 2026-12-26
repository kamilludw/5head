using FiveHead;

/// <summary>Units per campaign and group, with the totals that the limits and penalties need.</summary>
internal sealed class Plan(Campaign[] campaigns, Group[] groups)
{
    private const int Moves = 320_000;
    private const double Hottest = 30;
    private const double Coldest = 0.05;

    /// <summary>The exponential of less than this is as good as never.</summary>
    private const double Hopeless = -30;

    private readonly int[] spent = new int[campaigns.Length];
    private readonly int[] byGroup = new int[groups.Length];
    private readonly int[,] byCategory = new int[Campaign.Categories, groups.Length];
    private readonly int[,] byMarket = new int[campaigns.Length, Pool.Countries.Length];

    public int[,] Units { get; } = new int[campaigns.Length, groups.Length];

    private int BudgetLeft(int c) => campaigns[c].Budget - spent[c];

    private int RoomInCategory(int c, int g) => groups[g].CategoryCap - byCategory[campaigns[c].Category, g];

    /// <summary>Units beyond the campaign's minimum in the market; negative if some are missing.</summary>
    private int Surplus(int c, int market) => byMarket[c, market] - campaigns[c].Minimums[market];

    /// <summary>What the score would gain from <paramref name="delta"/> more units.</summary>
    private double Gain(int c, int g, int delta)
    {
        var (campaign, group) = (campaigns[c], groups[g]);
        var value = campaign.Values[g];
        var units = Units[c, g];
        var inGroup = byGroup[g];
        var inMarket = byMarket[c, group.Market];
        return group.ValueOf(value, units + delta) - group.ValueOf(value, units)
            - (group.Crowding(inGroup + delta) - group.Crowding(inGroup))
            - (campaign.MarketPenalty(group.Market, inMarket + delta) - campaign.MarketPenalty(group.Market, inMarket));
    }

    private void Add(int c, int g, int delta)
    {
        Units[c, g] += delta;
        spent[c] += delta;
        byGroup[g] += delta;
        byCategory[campaigns[c].Category, g] += delta;
        byMarket[c, groups[g].Market] += delta;
    }

    public double Score()
    {
        var score = 0.0;
        for (var c = 0; c < campaigns.Length; c++)
        {
            for (var g = 0; g < groups.Length; g++) score += groups[g].ValueOf(campaigns[c].Values[g], Units[c, g]);
            for (var market = 0; market < byMarket.GetLength(1); market++) score -= campaigns[c].MarketPenalty(market, byMarket[c, market]);
        }
        for (var g = 0; g < groups.Length; g++) score -= groups[g].Crowding(byGroup[g]);
        return score;
    }

    /// <summary>Returns the score reached and the number of moves kept.</summary>
    public (double Score, int Kept) Anneal(Rng rng)
    {
        var cooling = Maths.Exp(Maths.Ln(Coldest / Hottest) / Moves);
        var score = Score();
        var kept = 0;
        var temperature = Hottest;
        for (var move = 0; move < Moves; move++)
        {
            temperature *= cooling;
            var c = rng.Below(campaigns.Length);
            var a = rng.Below(groups.Length);
            var b = rng.Below(groups.Length);
            var units = 1 + rng.Below(4);
            var kind = rng.Below(4);
            var (takes, adds) = (kind != 1, kind != 0);
            if (takes && Units[c, a] < units || adds && RoomInCategory(c, b) < units) continue;
            if (takes && adds && a == b || !takes && BudgetLeft(c) < units) continue;

            var change = 0.0;
            if (takes)
            {
                change += Gain(c, a, -units);
                Add(c, a, -units);
            }
            if (adds)
            {
                change += Gain(c, b, units);
                Add(c, b, units);
            }
            if (change >= 0 || change / temperature > Hopeless && rng.Float() < Maths.Exp(change / temperature))
            {
                score += change;
                kept++;
                continue;
            }
            if (takes) Add(c, a, units);
            if (adds) Add(c, b, -units);
        }
        return (score, kept);
    }

    /// <summary>Moves single units until every campaign has its minimums, or cannot; returns how many it moved.</summary>
    public int Repair()
    {
        var moved = 0;
        for (var c = 0; c < campaigns.Length; c++)
        {
            for (var market = 0; market < byMarket.GetLength(1); market++)
            {
                while (Surplus(c, market) < 0 && TryMoveInto(c, market)) moved++;
            }
        }
        return moved;
    }

    /// <summary>Gives the campaign one more unit in the market; false if there is no room or nothing to spare.</summary>
    private bool TryMoveInto(int c, int market)
    {
        if (BestGroup(c, 1, g => groups[g].Market == market && RoomInCategory(c, g) > 0) is not { } to) return false;
        if (BudgetLeft(c) == 0)
        {
            if (BestGroup(c, -1, g => groups[g].Market != market && Units[c, g] > 0 && Surplus(c, groups[g].Market) > 0) is not { } from) return false;
            Add(c, from, -1);
        }
        Add(c, to, 1);
        return true;
    }

    /// <summary>The group among those allowed where <paramref name="delta"/> more units gain most; the first of equals.</summary>
    private int? BestGroup(int c, int delta, Predicate<int> isAllowed)
    {
        int? best = null;
        var bestGain = double.NegativeInfinity;
        for (var g = 0; g < groups.Length; g++)
        {
            if (!isAllowed(g)) continue;
            var gain = Gain(c, g, delta);
            if (gain <= bestGain) continue;
            best = g;
            bestGain = gain;
        }
        return best;
    }

    /// <summary>Units that the minimums still lack.</summary>
    public int CountMissing()
    {
        var missing = 0;
        for (var c = 0; c < campaigns.Length; c++)
        {
            for (var market = 0; market < byMarket.GetLength(1); market++) missing += Math.Max(-Surplus(c, market), 0);
        }
        return missing;
    }
}
