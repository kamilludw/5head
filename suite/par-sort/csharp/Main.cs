using FiveHead;

const int Records = 240_000;
const int Threads = 4;
const int Block = 40_000;

var records = MakeRecords(new Rng(1));

Bench.Run(args, i =>
{
    var start = new Rng((uint)i).Below(Records - Threads * Block + 1);
    var sorting = Enumerable.Range(0, Threads).Select(t =>
    {
        var from = start + t * Block;
        return Task.Run(() => SortBlock(records.AsSpan(from, Block)));
    });
    var blocks = Task.WhenAll(sorting).Result;
    var merged = Merge(blocks);
    var totals = new Dictionary<string, Totals>();
    foreach (var (campaign, sum) in blocks.SelectMany(block => block.Totals)) TotalsOf(totals, campaign).Add(sum.Plays, sum.Impressions, sum.RevenueCents);

    var hash = new Hash();
    foreach (var record in merged) hash.AddInt(record.Id);
    foreach (var record in merged.Take(1000))
    {
        hash.AddString(record.Screen);
        hash.AddString(record.Campaign);
    }
    foreach (var (campaign, sum) in totals.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(campaign);
        hash.AddInt(sum.Plays);
        hash.AddInt(sum.Impressions);
        hash.AddInt(sum.RevenueCents);
    }
    return hash.Value;
});

static PlayRecord[] MakeRecords(Rng rng)
{
    var records = new PlayRecord[Records];
    for (var n = 0; n < records.Length; n++)
    {
        var screen = $"SCR-{rng.Below(20_000):D6}";
        var u = rng.Float();
        // Arguments are evaluated from left to right, which is the order of the draws.
        records[n] = new PlayRecord(
            n + 1, screen, $"cmp-{(int)(u * u * 500):D3}", 50 + rng.Below(2000), 1 + rng.Below(400), 1_790_000_000 + rng.Below(604_800));
    }
    return records;
}

static SortedBlock SortBlock(ReadOnlySpan<PlayRecord> block)
{
    var records = block.ToArray();
    Array.Sort(records, PlayRecord.Compare);
    var totals = new Dictionary<string, Totals>();
    foreach (var record in records) TotalsOf(totals, record.Campaign).Add(1, record.Impressions, record.PriceCents);
    return new SortedBlock(records, totals);
}

static Totals TotalsOf(Dictionary<string, Totals> totals, string campaign)
{
    if (!totals.TryGetValue(campaign, out var sum)) totals[campaign] = sum = new Totals();
    return sum;
}

static List<PlayRecord> Merge(SortedBlock[] blocks)
{
    var merged = new List<PlayRecord>();
    var positions = new int[blocks.Length];
    while (true)
    {
        PlayRecord? first = null;
        var from = 0;
        for (var b = 0; b < blocks.Length; b++)
        {
            var records = blocks[b].Records;
            if (positions[b] == records.Length) continue;
            var head = records[positions[b]];
            if (first is not null && PlayRecord.Compare(head, first) > 0) continue;
            first = head;
            from = b;
        }
        if (first is null) return merged;
        merged.Add(first);
        positions[from]++;
    }
}

internal sealed record PlayRecord(int Id, string Screen, string Campaign, int PriceCents, int Impressions, int PlayedAt)
{
    public static int Compare(PlayRecord a, PlayRecord b)
    {
        if (a.PriceCents != b.PriceCents) return b.PriceCents.CompareTo(a.PriceCents);
        if (a.PlayedAt != b.PlayedAt) return a.PlayedAt.CompareTo(b.PlayedAt);
        return a.Id.CompareTo(b.Id);
    }
}

internal sealed class Totals
{
    public int Plays { get; private set; }
    public int Impressions { get; private set; }
    public int RevenueCents { get; private set; }

    public void Add(int plays, int impressions, int revenueCents)
    {
        Plays += plays;
        Impressions += impressions;
        RevenueCents += revenueCents;
    }
}

internal sealed record SortedBlock(PlayRecord[] Records, Dictionary<string, Totals> Totals);
