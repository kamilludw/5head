using FiveHead;

/// <summary>The screens of one market and kind of place. Money is counted in units.</summary>
/// <param name="Comfortable">Units that all campaigns can spend before they get in each other's way.</param>
/// <param name="CategoryCap">Most units per category.</param>
internal sealed record Group(int Market, double People, double ImpressionsPerUnit, int Comfortable, int CategoryCap)
{
    public const int Kinds = 4;
    public static readonly int Count = Pool.Countries.Length * Kinds;

    private const double CentsPerUnit = 10_000;

    /// <summary>How often each person sees the network in a week.</summary>
    private const double Frequency = 20;
    private const double CrowdingWeight = 0.5;

    public static Group[] MakeAll(Screen[] pool)
    {
        var totals = new (int Screens, long Audience, long Floors)[Count];
        foreach (var screen in pool)
        {
            var kind = Array.IndexOf(Pool.Venues, screen.Venue) % Kinds;
            ref var total = ref totals[Array.IndexOf(Pool.Countries, screen.Country) * Kinds + kind];
            total.Screens++;
            total.Audience += screen.WeeklyImpressions;
            total.Floors += screen.FloorCents;
        }
        return totals.Select((total, g) =>
        {
            var price = total.Floors / total.Screens;
            var sellableCents = total.Audience * price / 1000.0;
            return new Group(
                g / Kinds, total.Audience / Frequency, CentsPerUnit / price * 1000,
                (int)(sellableCents / 4 / CentsPerUnit), (int)(sellableCents * 12 / 100 / CentsPerUnit));
        }).ToArray();
    }

    /// <summary>What the units are worth to a campaign.</summary>
    public double ValueOf(double valuePerThousand, int units)
    {
        var reached = People * (1 - Maths.Exp(-(units * ImpressionsPerUnit) / People));
        return valuePerThousand * reached / 1000;
    }

    public double Crowding(int units)
    {
        double excess = Math.Max(units - Comfortable, 0);
        return CrowdingWeight * excess * excess;
    }
}
