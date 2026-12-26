using FiveHead;

var plays = new Plays();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < 10; n++)
    {
        var report = Query.Draw(rng, plays).Run();
        hash.AddInt(report.Selected);
        hash.AddInt(report.Groups);
        foreach (var group in report.Top)
        {
            hash.AddString(group.LabelA);
            hash.AddString(group.LabelB);
            hash.AddInt(group.Rows);
            hash.AddInt(group.Total);
            hash.AddFloat(group.Average);
        }
    }
    return hash.Value;
});

/// <summary>Text with a dictionary: a code is a place in the list of distinct values.</summary>
internal sealed class TextColumn
{
    private readonly Dictionary<string, ushort> codeOf = [];

    public List<string> Values { get; } = [];
    public ushort[] Codes { get; } = new ushort[Plays.RowCount];

    public void Set(int row, string value)
    {
        if (!codeOf.TryGetValue(value, out var code))
        {
            code = (ushort)Values.Count;
            Values.Add(value);
            codeOf.Add(value, code);
        }
        Codes[row] = code;
    }
}

internal sealed class Plays
{
    public const int RowCount = 500_000;
    private const int ScreenCount = 20_000;
    private const int CampaignCount = 1500;
    private const int DayCount = 90;

    public static readonly string[] Seasons = ["spring", "summer", "autumn", "winter"];
    public static readonly string[] Products = ["coffee", "shoes", "phone", "car", "bank", "travel", "juice", "games", "books", "music", "pizza", "garden"];
    private static readonly int[] Lengths = [5, 10, 15, 20, 30];

    public int[] Day { get; } = new int[RowCount];
    public int[] Hour { get; } = new int[RowCount];
    public int[] Seconds { get; } = new int[RowCount];
    public int[] Impressions { get; } = new int[RowCount];
    public int[] Cents { get; } = new int[RowCount];
    public TextColumn Country { get; } = new();
    public TextColumn City { get; } = new();
    public TextColumn Venue { get; } = new();
    public TextColumn Format { get; } = new();
    public TextColumn Campaign { get; } = new();
    public TextColumn Advertiser { get; } = new();

    public Plays()
    {
        var campaignRng = new Rng(6);
        var campaigns = new (string Name, string Advertiser)[CampaignCount];
        for (var c = 0; c < campaigns.Length; c++)
            campaigns[c] = ($"{Seasons[campaignRng.Below(4)]} {Products[campaignRng.Below(12)]} {c}", $"advertiser {campaignRng.Below(200)}");

        var pool = Pool.Make(ScreenCount, 5);
        var rng = new Rng(7);
        for (var row = 0; row < RowCount; row++)
        {
            var u = rng.Float();
            var screen = pool[(int)(u * u * ScreenCount)];
            var v = rng.Float();
            var (campaign, advertiser) = campaigns[(int)(v * v * CampaignCount)];
            Day[row] = row * DayCount / RowCount;
            Hour[row] = screen.OpenHour + rng.Below(screen.CloseHour - screen.OpenHour);
            Seconds[row] = Lengths[rng.Below(5)];
            Impressions[row] = 1 + screen.WeeklyImpressions * (50 + rng.Below(100)) / 10_000;
            Cents[row] = 1 + screen.FloorCents * (100 + rng.Below(200)) / 1000;
            Country.Set(row, screen.Country);
            City.Set(row, screen.City);
            Venue.Set(row, screen.Venue);
            Format.Set(row, $"{screen.Width}x{screen.Height}");
            Campaign.Set(row, campaign);
            Advertiser.Set(row, advertiser);
        }
    }
}

internal abstract record Filter
{
    /// <summary>Keeps the rows that match, in place, and returns the part of <paramref name="rows"/> that has them.</summary>
    public abstract Span<int> Narrow(Span<int> rows);
}

internal sealed record RangeFilter(int[] Column, int Min, int Max) : Filter
{
    public override Span<int> Narrow(Span<int> rows)
    {
        var kept = 0;
        foreach (var row in rows)
        {
            var value = Column[row];
            if (value >= Min && value <= Max) rows[kept++] = row;
        }
        return rows[..kept];
    }
}

internal sealed record TextFilter(TextColumn Column, Func<string, bool> IsMatch) : Filter
{
    public override Span<int> Narrow(Span<int> rows)
    {
        var matches = Column.Values.Select(IsMatch).ToArray();
        var kept = 0;
        foreach (var row in rows)
        {
            if (matches[Column.Codes[row]]) rows[kept++] = row;
        }
        return rows[..kept];
    }
}

internal enum Ranking { Total, Average, Rows }

internal readonly record struct Group(string LabelA, string LabelB, int Rows, long Total, double Average)
{
    public double ValueBy(Ranking ranking) => ranking switch
    {
        Ranking.Total => Total,
        Ranking.Average => Average,
        _ => Rows,
    };
}

internal sealed record Report(int Selected, int Groups, List<Group> Top);

internal sealed record Query(Filter[] Filters, TextColumn A, TextColumn B, int[] Measure, Ranking Ranking)
{
    private const int TopCount = 10;
    private const int MinGroupRows = 5;

    public static Query Draw(Rng rng, Plays plays)
    {
        var hour = rng.Below(16);
        var hours = new RangeFilter(plays.Hour, hour, hour + 4 + rng.Below(8));
        var day = rng.Below(60);
        var days = new RangeFilter(plays.Day, day, day + 14 + rng.Below(28));
        Filter[] filters = [hours, days, DrawTextFilter(rng, plays)];
        var first = rng.Below(3);
        TextColumn[] columns = [plays.Country, plays.City, plays.Venue, plays.Format, plays.Campaign, plays.Advertiser];
        var a = rng.Below(6);
        var b = (a + 1 + rng.Below(5)) % 6;
        int[][] measures = [plays.Cents, plays.Impressions, plays.Seconds];
        return new Query([.. filters[first..], .. filters[..first]], columns[a], columns[b], measures[rng.Below(3)], (Ranking)rng.Below(3));
    }

    private static TextFilter DrawTextFilter(Rng rng, Plays plays)
    {
        if (rng.Below(2) == 0)
        {
            var countries = new string[3 + rng.Below(4)];
            for (var c = 0; c < countries.Length; c++) countries[c] = Pool.Countries[rng.Below(12)];
            return new TextFilter(plays.Country, countries.Contains);
        }
        string[] words = [.. Plays.Seasons, .. Plays.Products];
        var word = words[rng.Below(16)];
        return new TextFilter(plays.Campaign, name => name.Contains(word));
    }

    public Report Run()
    {
        Span<int> selected = Enumerable.Range(0, Plays.RowCount).ToArray();
        foreach (var filter in Filters) selected = filter.Narrow(selected);

        var sizeB = B.Values.Count;
        var rows = new int[A.Values.Count * sizeB];
        var totals = new long[rows.Length];
        foreach (var row in selected)
        {
            var g = A.Codes[row] * sizeB + B.Codes[row];
            rows[g]++;
            totals[g] += Measure[row];
        }

        var groups = 0;
        var top = new List<Group>();
        for (var g = 0; g < rows.Length; g++)
        {
            if (rows[g] == 0) continue;
            groups++;
            if (rows[g] < MinGroupRows) continue;
            var group = new Group(A.Values[g / sizeB], B.Values[g % sizeB], rows[g], totals[g], (double)totals[g] / rows[g]);
            var at = top.Count;
            while (at > 0 && top[at - 1].ValueBy(Ranking) < group.ValueBy(Ranking)) at--;
            if (at == TopCount) continue;
            top.Insert(at, group);
            if (top.Count > TopCount) top.RemoveAt(TopCount);
        }
        return new Report(selected.Length, groups, top);
    }
}
