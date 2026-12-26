using System.Threading.Channels;
using FiveHead;

const int Screens = 5000;
const int RoundBlocks = 240;
const int Enrichers = 2;
const int Queue = 4;

var screens = Pool.Make(Screens, 1);
var log = Log.Make(screens);
var tables = new Tables(screens);

Bench.Run(args, i =>
{
    var firstBlock = new Rng((uint)i).Below(Log.Blocks - RoundBlocks + 1);
    var totals = RunPipeline(log, tables, firstBlock).Result;

    var hash = new Hash();
    hash.AddInt(totals.Rejects.Unreadable);
    hash.AddInt(totals.Rejects.Forged);
    hash.AddInt(totals.Rejects.Unknown);
    foreach (var (key, place) in totals.Places.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(key);
        hash.AddInt(place.Plays);
        hash.AddInt(place.Qualified);
        hash.AddInt(place.Impressions);
        hash.AddInt(place.RevenueCents);
    }
    foreach (var (name, campaign) in totals.Campaigns.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(name);
        hash.AddString(campaign.Advertiser);
        hash.AddInt(campaign.Plays);
        hash.AddInt(campaign.RevenueCents);
        hash.AddInt(campaign.Screens.Count);
        hash.AddInt(campaign.Last.Id);
        hash.AddString(campaign.Last.Screen);
    }
    return hash.Value;
});

static async Task<Totals> RunPipeline(string[] log, Tables tables, int firstBlock)
{
    var parsed = new Channel<Batch<Play>>[Enrichers];
    for (var n = 0; n < parsed.Length; n++) parsed[n] = Channel.CreateBounded<Batch<Play>>(Queue);
    var enriched = Channel.CreateBounded<Batch<EnrichedPlay>>(Queue);

    var parsing = Task.Run(async () =>
    {
        for (var n = 0; n < RoundBlocks; n++)
        {
            await parsed[n % Enrichers].Writer.WriteAsync(Play.ParseBlock(log[firstBlock + n], firstBlock + n));
        }
        foreach (var plays in parsed) plays.Writer.Complete();
    });
    var enriching = Array.ConvertAll(parsed, plays => Task.Run(async () =>
    {
        await foreach (var batch in plays.Reader.ReadAllAsync()) await enriched.Writer.WriteAsync(tables.Enrich(batch));
    }));
    var aggregating = Task.Run(async () =>
    {
        var totals = new Totals();
        await foreach (var batch in enriched.Reader.ReadAllAsync()) totals.Add(batch);
        return totals;
    });

    await Task.WhenAll([parsing, .. enriching]);
    enriched.Writer.Complete();
    return await aggregating;
}
