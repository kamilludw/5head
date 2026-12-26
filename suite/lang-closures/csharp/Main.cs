using FiveHead;

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var chains = new Rule[500];
    for (var c = 0; c < chains.Length; c++) chains[c] = Draw.Chain(rng);
    var totals = new double[chains.Length];
    for (var n = 0; n < 2000; n++)
    {
        var price = 50 + rng.Float() * 1950;
        for (var c = 0; c < chains.Length; c++) totals[c] += chains[c](price);
    }
    var hash = new Hash();
    foreach (var total in totals) hash.AddFloat(total);
    return hash.Value;
});

/// <summary>From a price to a price, in cents.</summary>
internal delegate double Rule(double price);

internal static class Rules
{
    public static Rule Scale(double factor) => price => price * factor;

    public static Rule Add(double amount) => price => price + amount;

    public static Rule Clamp(double low, double high) => price => Math.Min(Math.Max(price, low), high);

    public static Rule RoundTo(double step) => price => Math.Floor(price / step + 0.5) * step;

    public static Rule When(double threshold, Rule above, Rule below) => price => price >= threshold ? above(price) : below(price);

    public static Rule EveryNth(int n, Rule rule)
    {
        var calls = 0;
        return price => ++calls % n == 0 ? rule(price) : price;
    }

    /// <summary>Pulls each price towards the mean of all it has seen.</summary>
    public static Rule TowardsMean(double weight)
    {
        var count = 0.0;
        var mean = 0.0;
        return price =>
        {
            count++;
            mean += (price - mean) / count;
            return price + (mean - price) * weight;
        };
    }

    public static Rule Compose(Rule first, Rule second) => price => second(first(price));
}

/// <summary>Arguments are evaluated from left to right, which is the order of the draws.</summary>
internal static class Draw
{
    public static Rule Chain(Rng rng)
    {
        var length = 3 + rng.Below(6);
        var chain = AnyRule(rng);
        for (var n = 1; n < length; n++) chain = Rules.Compose(chain, AnyRule(rng));
        return chain;
    }

    private static Rule AnyRule(Rng rng) => rng.Below(8) switch
    {
        4 or 5 => Rules.When(200 + rng.Float() * 1200, SimpleRule(rng), SimpleRule(rng)),
        6 => Rules.EveryNth(2 + rng.Below(9), SimpleRule(rng)),
        7 => Rules.TowardsMean(rng.Float() * 0.5),
        _ => SimpleRule(rng),
    };

    private static Rule SimpleRule(Rng rng) => rng.Below(4) switch
    {
        0 => Rules.Scale(0.8 + rng.Float() * 0.4),
        1 => Rules.Add((rng.Float() - 0.4) * 200),
        2 => Clamp(rng),
        _ => Rules.RoundTo(5 * (1 + rng.Below(10))),
    };

    private static Rule Clamp(Rng rng)
    {
        var low = 50 + rng.Float() * 400;
        return Rules.Clamp(low, low + 200 + rng.Float() * 1500);
    }
}
