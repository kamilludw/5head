using FiveHead;

/// <param name="MarketLimit">Units it can spend in one market without a penalty.</param>
/// <param name="Values">Value of a thousand people, by group.</param>
/// <param name="Minimums">Least units, by market.</param>
internal sealed record Campaign(int Category, int Budget, int MarketLimit, double[] Values, int[] Minimums)
{
    public const int Categories = 6;

    /// <summary>What people outside its home markets are worth, against 1 at home.</summary>
    private const double Abroad = 0.25;
    private const double ConcentrationWeight = 0.2;
    private const double MissingWeight = 6;

    public static Campaign Draw(Rng rng)
    {
        var category = rng.Below(Categories);
        var budget = 40 + rng.Below(120);
        var kindValues = new double[Group.Kinds];
        for (var kind = 0; kind < kindValues.Length; kind++) kindValues[kind] = 0.5 + rng.Float();
        var marketValues = new double[Pool.Countries.Length];
        for (var market = 0; market < marketValues.Length; market++) marketValues[market] = rng.Below(3) == 0 ? 1 : Abroad;
        var values = new double[Group.Count];
        for (var g = 0; g < values.Length; g++) values[g] = kindValues[g % Group.Kinds] * marketValues[g / Group.Kinds];
        var minimums = new int[marketValues.Length];
        for (var n = 0; n < 3; n++)
        {
            var market = rng.Below(minimums.Length);
            minimums[market] = budget * (5 + rng.Below(10)) / 100;
        }
        return new Campaign(category, budget, budget / 4, values, minimums);
    }

    public double MarketPenalty(int market, int units)
    {
        double excess = Math.Max(units - MarketLimit, 0);
        double missing = Math.Max(Minimums[market] - units, 0);
        return ConcentrationWeight * excess * excess + MissingWeight * missing;
    }
}
