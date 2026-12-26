using FiveHead;

var cache = new Cache(400_000);
var now = 0;
var setup = new Rng(1);
for (var n = 0; n < 600_000; n++)
{
    now++;
    PutNew(setup, DrawKey(setup));
}

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i + 100);
    var hash = new Hash();
    for (var n = 1; n <= 100_000; n++)
    {
        now++;
        var key = DrawKey(rng);
        switch (rng.Below(20))
        {
            case < 14:
                if (cache.TryGet(key, now, out var profile)) HashProfile(hash, profile);
                else PutNew(rng, key);
                break;
            case < 19:
                PutNew(rng, key);
                break;
            default:
                cache.Delete(key);
                break;
        }
        if (n % 10_000 == 0) cache.Sweep(now, 5000);
    }
    foreach (var n in (ReadOnlySpan<int>)[cache.Count, cache.Hits, cache.Misses, cache.Expired, cache.Evicted]) hash.AddInt(n);
    foreach (var key in cache.NewestKeys(1000)) hash.AddInt(key);
    return hash.Value;
});

static int DrawKey(Rng rng)
{
    var u = rng.Float();
    return (int)(u * u * 1_000_000);
}

void PutNew(Rng rng, int key)
{
    var profile = Profile.Draw(rng, now);
    cache.Put(key, profile, now + 50_000 + rng.Below(1_000_000));
}

static void HashProfile(Hash hash, Profile profile)
{
    hash.AddInt(profile.BidCents);
    hash.AddInt(profile.SeenAt);
    foreach (var segment in profile.Segments) hash.AddInt(segment);
}

internal readonly record struct Profile(int[] Segments, int BidCents, int SeenAt)
{
    public static Profile Draw(Rng rng, int now)
    {
        var segments = new int[rng.Below(4) + 2];
        for (var s = 0; s < segments.Length; s++) segments[s] = rng.Below(5000);
        return new Profile(segments, rng.Below(2000), now);
    }
}

internal sealed class Cache(int capacity)
{
    private readonly record struct Entry(int Key, Profile Value, int ExpiresAt);

    private readonly Dictionary<int, LinkedListNode<Entry>> nodes = [];
    private readonly LinkedList<Entry> newestFirst = new();

    public int Count => nodes.Count;
    public int Hits { get; private set; }
    public int Misses { get; private set; }
    public int Expired { get; private set; }
    public int Evicted { get; private set; }

    public bool TryGet(int key, int now, out Profile value)
    {
        value = default;
        if (!nodes.TryGetValue(key, out var node))
        {
            Misses++;
            return false;
        }
        if (node.Value.ExpiresAt <= now)
        {
            Remove(node);
            Expired++;
            Misses++;
            return false;
        }
        Hits++;
        MakeNewest(node);
        value = node.Value.Value;
        return true;
    }

    public void Put(int key, Profile value, int expiresAt)
    {
        var entry = new Entry(key, value, expiresAt);
        if (nodes.TryGetValue(key, out var node))
        {
            node.Value = entry;
            MakeNewest(node);
            return;
        }
        nodes.Add(key, newestFirst.AddFirst(entry));
        if (nodes.Count > capacity && newestFirst.Last is { } oldest)
        {
            Remove(oldest);
            Evicted++;
        }
    }

    public void Delete(int key)
    {
        if (nodes.TryGetValue(key, out var node)) Remove(node);
    }

    /// <summary>Removes what has expired among the <paramref name="limit"/> oldest entries.</summary>
    public void Sweep(int now, int limit)
    {
        var node = newestFirst.Last;
        for (var n = 0; n < limit && node is not null; n++)
        {
            var newer = node.Previous;
            if (node.Value.ExpiresAt <= now)
            {
                Remove(node);
                Expired++;
            }
            node = newer;
        }
    }

    public IEnumerable<int> NewestKeys(int limit) => newestFirst.Take(limit).Select(entry => entry.Key);

    private void Remove(LinkedListNode<Entry> node)
    {
        nodes.Remove(node.Value.Key);
        newestFirst.Remove(node);
    }

    private void MakeNewest(LinkedListNode<Entry> node)
    {
        newestFirst.Remove(node);
        newestFirst.AddFirst(node);
    }
}
