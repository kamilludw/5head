using FiveHead;

internal enum Relation
{
    AtMost,
    AtLeast,
    Equal,
}

/// <summary>A sum of variables times coefficients, compared with a limit of at least 0.</summary>
internal sealed record Constraint(double[] Coefficients, Relation Relation, double Limit);

/// <summary>Maximise the objective over variables of at least 0.</summary>
internal sealed record Programme(double[] Objective, List<Constraint> Constraints)
{
    public const int Screens = 24;
    private const int Campaigns = 10;

    /// <summary>The first screens are at stations.</summary>
    private const int Stations = 8;

    private readonly record struct Pair(int Campaign, int Screen, double Attention, double Price);

    private readonly record struct Campaign(double Goal, double StationShare, double BudgetFactor);

    public static Programme Draw(Rng rng)
    {
        var capacities = new double[Screens];
        for (var s = 0; s < Screens; s++) capacities[s] = 20 + 60 * rng.Float();
        var campaigns = new Campaign[Campaigns];
        List<Pair> pairs = [];
        for (var c = 0; c < Campaigns; c++)
        {
            campaigns[c] = new Campaign(30 + 90 * rng.Float(), 0.1 + 0.3 * rng.Float(), 0.8 + 0.3 * rng.Float());
            for (var s = 0; s < Screens; s++)
            {
                if (rng.Below(100) < 45) pairs.Add(new Pair(c, s, 1 + 9 * rng.Float(), 2 + 8 * rng.Float()));
            }
        }

        double[] SumOver(Func<Pair, double> coefficient) => pairs.Select(coefficient).ToArray();

        List<Constraint> constraints = [];
        for (var s = 0; s < Screens; s++) constraints.Add(new Constraint(SumOver(pair => pair.Screen == s ? 1 : 0), Relation.AtMost, capacities[s]));
        for (var c = 0; c < Campaigns; c++)
        {
            var (goal, stationShare, budgetFactor) = campaigns[c];
            var prices = pairs.Where(pair => pair.Campaign == c).Select(pair => pair.Price).ToList();
            constraints.Add(new Constraint(SumOver(pair => pair.Campaign == c ? 1 : 0), Relation.Equal, goal));
            constraints.Add(new Constraint(SumOver(pair => pair.Campaign == c && pair.Screen < Stations ? 1 : 0), Relation.AtLeast, stationShare * goal));
            constraints.Add(new Constraint(
                SumOver(pair => pair.Campaign == c ? pair.Price : 0), Relation.AtMost, budgetFactor * goal * prices.Sum() / Math.Max(prices.Count, 1)));
        }
        return new Programme(SumOver(pair => pair.Attention), constraints);
    }
}
