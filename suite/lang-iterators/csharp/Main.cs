using FiveHead;

const int Far = 1_000_000;

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var q = 0; q < 400; q++)
    {
        var seed = rng.Next();
        var first = rng.Below(1_000_000);
        var size = 8 + rng.Below(17);
        var end = 50_000 + rng.Below(100_000);
        hash.Add(AudienceBlocks(seed, first, size));
        hash.AddInt(OpenHours(seed));
        hash.Add(BidsInWindow(seed, first, end));
    }
    return hash.Value;
});

static uint AudienceBlocks(uint seed, int first, int size) =>
    Enumerable.Range(first, 4000)
        .Select(n => Mix(seed, n))
        .Where(h => h % 10 < 7)
        .Select(h => (int)(h % 1000))
        .Chunk(size)
        .Select(block => block.Sum())
        .Aggregate(0u, Roll);

static int OpenHours(uint seed) =>
    Enumerable.Range(0, 250)
        .SelectMany(screen => HoursBetween(5 + screen % 4, 20 + screen % 5).Select(hour => (int)(Mix(seed, screen * 24 + hour) % 500)))
        .Where(audience => audience >= 50)
        .Sum();

static uint BidsInWindow(uint seed, int first, int end)
{
    var times = Enumerable.Range(0, Far).Select(n => n * 50 + (int)(Mix(seed, n) % 50)).TakeWhile(time => time < end);
    var bids = Enumerable.Range(first, Far).Select(n => 100 + (int)(Mix(seed, n) % 900));
    return times.Zip(bids, (time, bid) => (Time: time, Bid: bid))
        .Where(offer => (offer.Time + offer.Bid) % 3 != 0)
        .Aggregate(0u, (total, offer) => Roll(total, offer.Time ^ offer.Bid));
}

static IEnumerable<int> HoursBetween(int opens, int closes) => Enumerable.Range(opens, closes - opens);

/// <summary>A scrambled number.</summary>
static uint Mix(uint seed, int n)
{
    var h = ((uint)n ^ seed) * 0x9e3779b1;
    return h ^ h >> 15;
}

static uint Roll(uint total, int n) => total * 31 + (uint)n;
