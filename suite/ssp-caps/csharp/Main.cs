using FiveHead;

const int DeviceCount = 2000;
const int CampaignCount = 60;
const int Requests = 100_000;
const int SweepSeconds = 7200;

var deviceRng = new Rng(31);
var devices = new string[DeviceCount];
for (var n = 0; n < devices.Length; n++) devices[n] = $"{deviceRng.Next():x8}{deviceRng.Next():x8}";

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var campaigns = new Campaign[CampaignCount];
    for (var id = 0; id < campaigns.Length; id++) campaigns[id] = Campaign.Draw(rng);
    var caps = new Caps(campaigns);
    var hash = new Hash();
    var now = 0;
    var nextSweep = SweepSeconds;
    for (var n = 0; n < Requests; n++)
    {
        now += rng.Below(5);
        var device = devices[DrawSkewed(rng, DeviceCount)];
        var candidates = new int[2 + rng.Below(5)];
        for (var c = 0; c < candidates.Length; c++) candidates[c] = DrawSkewed(rng, CampaignCount);
        if (now >= nextSweep)
        {
            var (dropped, entries) = caps.Sweep(now);
            hash.AddInt(dropped);
            hash.AddInt(caps.DeviceCount);
            hash.AddInt(entries);
            nextSweep += SweepSeconds;
        }
        // The low 32 bits of -1 are 2^32 - 1.
        hash.AddInt(caps.Serve(device, candidates, now) ?? -1);
    }
    foreach (var campaign in campaigns)
    {
        hash.AddInt(campaign.Served);
        hash.AddInt(campaign.RefusedByHour);
        hash.AddInt(campaign.RefusedByDay);
    }
    return hash.Value;
});

// Low indexes are more likely.
static int DrawSkewed(Rng rng, int n)
{
    var u = rng.Float();
    return (int)(u * u * n);
}

internal sealed class Campaign(int perHour, int perDay)
{
    public int PerHour => perHour;
    public int PerDay => perDay;
    public int Served { get; set; }
    public int RefusedByHour { get; set; }
    public int RefusedByDay { get; set; }

    public static Campaign Draw(Rng rng)
    {
        var perHour = 1 + rng.Below(3);
        return new Campaign(perHour, perHour + rng.Below(6));
    }
}

internal enum Verdict
{
    Free,
    HourReached,
    DayReached,
}

/// <summary>When one campaign was shown to one device within the last day, oldest first.</summary>
internal sealed class Servings
{
    private const int Hour = 3600;
    private const int Day = 86_400;

    private readonly List<int> times = [];

    public int Count => times.Count;

    public void Add(int now) => times.Add(now);

    /// <summary>Forgets what is older than a day and returns how many that were.</summary>
    public int Expire(int now)
    {
        var expired = 0;
        while (expired < times.Count && times[expired] <= now - Day) expired++;
        if (expired > 0) times.RemoveRange(0, expired);
        return expired;
    }

    public int CountLastHour(int now)
    {
        var count = 0;
        while (count < times.Count && times[^(count + 1)] > now - Hour) count++;
        return count;
    }
}

internal sealed class Caps(Campaign[] campaigns)
{
    private readonly Dictionary<string, Dictionary<int, Servings>> devices = [];

    public int DeviceCount => devices.Count;

    /// <summary>Serves the first candidate that is under its caps, if any.</summary>
    public int? Serve(string device, int[] candidates, int now)
    {
        foreach (var id in candidates)
        {
            var campaign = campaigns[id];
            switch (Check(device, id, now))
            {
                case Verdict.Free:
                    Add(device, id, now);
                    campaign.Served++;
                    return id;
                case Verdict.HourReached:
                    campaign.RefusedByHour++;
                    break;
                case Verdict.DayReached:
                    campaign.RefusedByDay++;
                    break;
            }
        }
        return null;
    }

    /// <summary>Drops what is older than a day everywhere, and returns the servings dropped and the entries left.</summary>
    public (int Dropped, int Entries) Sweep(int now)
    {
        var (dropped, entries) = (0, 0);
        foreach (var (device, byCampaign) in devices)
        {
            foreach (var (id, servings) in byCampaign)
            {
                dropped += servings.Expire(now);
                if (servings.Count == 0) byCampaign.Remove(id);
            }
            entries += byCampaign.Count;
            if (byCampaign.Count == 0) devices.Remove(device);
        }
        return (dropped, entries);
    }

    private Verdict Check(string device, int id, int now)
    {
        if (!devices.TryGetValue(device, out var byCampaign) || !byCampaign.TryGetValue(id, out var servings)) return Verdict.Free;
        servings.Expire(now);
        if (servings.Count >= campaigns[id].PerDay) return Verdict.DayReached;
        return servings.CountLastHour(now) >= campaigns[id].PerHour ? Verdict.HourReached : Verdict.Free;
    }

    private void Add(string device, int id, int now)
    {
        if (!devices.TryGetValue(device, out var byCampaign)) devices[device] = byCampaign = [];
        if (!byCampaign.TryGetValue(id, out var servings)) byCampaign[id] = servings = new Servings();
        servings.Add(now);
    }
}
