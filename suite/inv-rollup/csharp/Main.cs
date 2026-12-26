using FiveHead;

var cells = Pool.Make(8000, 9).SelectMany(Cell.Of).ToArray();

Bench.Run(args, i =>
{
    var lines = Cube.Report(Cube.RollUp(Sale.Draw(new Rng((uint)i), cells)));
    var hash = new Hash();
    hash.AddInt(lines.Count);
    foreach (var (key, group, fill, perThousand, runningShare) in lines)
    {
        hash.AddString(key);
        hash.AddInt(group.Cells);
        hash.AddInt(group.Impressions);
        hash.AddInt(group.Sold);
        hash.AddInt(group.RevenueCents);
        hash.AddInt(group.HighestFloor);
        hash.AddFloat(fill);
        hash.AddFloat(perThousand);
        hash.AddFloat(runningShare);
    }
    return hash.Value;
});

/// <summary>One screen in one block of hours.</summary>
internal sealed record Cell(string Country, string Venue, string Size, string Block, int FloorCents, long Impressions)
{
    private const int BlockHours = 4;
    private static readonly string[] Blocks = ["00-04", "04-08", "08-12", "12-16", "16-20", "20-24"];

    public static IEnumerable<Cell> Of(Screen screen)
    {
        var totals = new long[Blocks.Length];
        foreach (var (hour, impressions) in Pool.HourlyImpressions(screen).Index()) totals[hour % 24 / BlockHours] += impressions;
        return Blocks.Zip(totals)
            .Where(block => block.Second > 0)
            .Select(block => new Cell(screen.Country, screen.Venue, $"{screen.Width}x{screen.Height}", block.First, screen.FloorCents, block.Second));
    }

    /// <summary>The group the cell belongs to in the combination <paramref name="mask"/>.</summary>
    public string Key(int mask) => string.Join(
        '|',
        (mask & 8) != 0 ? Country : "*",
        (mask & 4) != 0 ? Venue : "*",
        (mask & 2) != 0 ? Size : "*",
        (mask & 1) != 0 ? Block : "*");
}

internal readonly record struct Sale(Cell Cell, long Sold, long RevenueCents)
{
    public static List<Sale> Draw(Rng rng, Cell[] cells)
    {
        var maxFloor = 800 + rng.Below(1200);
        var busy = 20 + rng.Below(60);
        var sales = new List<Sale>();
        foreach (var cell in cells)
        {
            if (cell.FloorCents > maxFloor) continue;
            var share = Math.Min(busy + rng.Below(41), 100);
            var sold = cell.Impressions * share / 100;
            sales.Add(new Sale(cell, sold, sold * cell.FloorCents / 1000));
        }
        return sales;
    }
}

internal sealed class Group
{
    public int Cells { get; private set; }
    public long Impressions { get; private set; }
    public long Sold { get; private set; }
    public long RevenueCents { get; private set; }
    public int HighestFloor { get; private set; }

    public void Add(in Sale sale)
    {
        Cells++;
        Impressions += sale.Cell.Impressions;
        Sold += sale.Sold;
        RevenueCents += sale.RevenueCents;
        HighestFloor = Math.Max(HighestFloor, sale.Cell.FloorCents);
    }
}

internal sealed record Line(string Key, Group Group, double Fill, double PerThousand, double RunningShare);

internal static class Cube
{
    private const int Combinations = 16;

    /// <summary>One dictionary of groups per combination.</summary>
    public static Dictionary<string, Group>[] RollUp(List<Sale> sales)
    {
        var cube = new Dictionary<string, Group>[Combinations];
        for (var mask = 0; mask < cube.Length; mask++) cube[mask] = [];
        foreach (var sale in sales)
        {
            for (var mask = 0; mask < cube.Length; mask++)
            {
                var key = sale.Cell.Key(mask);
                if (!cube[mask].TryGetValue(key, out var group)) cube[mask][key] = group = new Group();
                group.Add(sale);
            }
        }
        return cube;
    }

    public static List<Line> Report(Dictionary<string, Group>[] cube)
    {
        var lines = new List<Line>();
        foreach (var groups in cube)
        {
            var total = groups.Values.Sum(group => group.RevenueCents);
            var running = 0L;
            foreach (var (key, group) in groups.OrderByDescending(entry => entry.Value.RevenueCents).ThenBy(entry => entry.Key, StringComparer.Ordinal))
            {
                running += group.RevenueCents;
                lines.Add(new Line(key, group, Ratio(group.Sold, group.Impressions), Ratio(group.RevenueCents * 1000, group.Sold), Ratio(running, total)));
            }
        }
        return lines;
    }

    private static double Ratio(long part, long whole) => whole == 0 ? 0 : (double)part / whole;
}
