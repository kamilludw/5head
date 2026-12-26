using FiveHead;

const int Campaigns = 60;

var slots = Slot.MakeAll(Pool.Make(600, 4));

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var freeBlocks = slots.Select(slot => slot.Capacity - slot.Capacity * rng.Below(60) / 100).ToArray();
    var campaigns = Enumerable.Range(1, Campaigns).Select(id => Campaign.Draw(rng, id)).ToArray();
    var plan = Plan.Make(campaigns, slots, freeBlocks);

    var hash = new Hash();
    hash.AddInt(plan.Blocks);
    hash.AddInt(plan.Cost);
    foreach (var allocation in plan.Allocations)
    {
        hash.AddInt(allocation.Campaign.Id);
        hash.AddInt(allocation.Delivered);
        hash.AddInt(allocation.Shortfall);
        hash.AddInt(allocation.Rows.Select(row => row.Slot.Screen.Id).Distinct().Count());
        hash.AddFloat(allocation.AverageCost);
        foreach (var (slot, blocks) in allocation.Rows)
        {
            hash.AddInt(slot.Screen.Id);
            hash.AddInt(slot.Daypart);
            hash.AddInt(blocks);
        }
    }
    return hash.Value;
});

/// <summary>A screen in one daypart, with the blocks a week holds.</summary>
internal sealed record Slot(Screen Screen, int Daypart, int Capacity)
{
    /// <summary>Impressions are allocated in blocks of this many.</summary>
    private const int Block = 1000;
    private static readonly int[] DaypartStarts = [0, 6, 10, 16, 20];

    /// <summary>All with any capacity.</summary>
    public static Slot[] MakeAll(Screen[] pool) => pool.SelectMany(OfScreen).Where(slot => slot.Capacity > 0).ToArray();

    private static IEnumerable<Slot> OfScreen(Screen screen)
    {
        var impressions = new int[DaypartStarts.Length];
        foreach (var (h, expected) in Pool.HourlyImpressions(screen).Index())
        {
            impressions[Array.FindLastIndex(DaypartStarts, start => start <= h % 24)] += expected;
        }
        return impressions.Select((total, daypart) => new Slot(screen, daypart, total / Block));
    }
}

/// <param name="VenuePenalties">What a block on each targeted venue costs on top of the screen's own price.</param>
/// <param name="Dayparts">Bit d is set if daypart d is targeted.</param>
internal sealed record Campaign(int Id, int Goal, HashSet<string> Countries, Dictionary<string, int> VenuePenalties, int Dayparts, int Category)
{
    // Arguments are evaluated from left to right, which is the order of the draws.
    public static Campaign Draw(Rng rng, int id) => new(
        id,
        100 + rng.Below(900),
        Pool.Countries.Where(_ => rng.Below(4) == 0).ToHashSet(),
        Pool.Venues.Select(venue => (Venue: venue, Penalty: rng.Below(12))).Where(target => target.Penalty < 8).ToDictionary(),
        1 + rng.Below(31),
        rng.Below(24));

    /// <summary>The cost of a block of this slot, or null if the campaign does not target it.</summary>
    public int? BlockCost(Slot slot)
    {
        var screen = slot.Screen;
        if ((Dayparts >> slot.Daypart & 1) == 0 || (screen.BlockedCategories >> Category & 1) == 1) return null;
        if (!Countries.Contains(screen.Country)) return null;
        return VenuePenalties.TryGetValue(screen.Venue, out var penalty) ? 1 + screen.FloorCents / 200 + penalty : null;
    }
}

internal readonly record struct Row(Slot Slot, int Blocks);

internal sealed record Allocation(Campaign Campaign, int Delivered, int Cost, Row[] Rows)
{
    public int Shortfall => Campaign.Goal - Delivered;

    public double AverageCost => Delivered == 0 ? 0 : (double)Cost / Delivered;
}

internal sealed record Plan(int Blocks, int Cost, Allocation[] Allocations)
{
    private readonly record struct Offer(Slot Slot, int Cost, int Edge);

    public static Plan Make(Campaign[] campaigns, Slot[] slots, int[] freeBlocks)
    {
        const int source = 0;
        const int sink = 1;
        const int firstCampaign = 2;
        var firstSlot = firstCampaign + campaigns.Length;
        var network = new FlowNetwork(firstSlot + slots.Length);
        for (var s = 0; s < slots.Length; s++) network.AddEdge(firstSlot + s, sink, freeBlocks[s], 0);
        var offers = new List<Offer>[campaigns.Length];
        for (var c = 0; c < campaigns.Length; c++)
        {
            var campaign = campaigns[c];
            network.AddEdge(source, firstCampaign + c, campaign.Goal, 0);
            offers[c] = [];
            for (var s = 0; s < slots.Length; s++)
            {
                if (campaign.BlockCost(slots[s]) is not { } blockCost) continue;
                offers[c].Add(new Offer(slots[s], blockCost, network.AddEdge(firstCampaign + c, firstSlot + s, campaign.Goal, blockCost)));
            }
        }

        var (blocks, cost) = network.MinCostMaxFlow(source, sink);

        var allocations = campaigns.Zip(offers, (campaign, eligible) => Allocate(campaign, eligible, network))
            .OrderByDescending(allocation => allocation.Shortfall).ThenBy(allocation => allocation.Campaign.Id).ToArray();
        return new Plan(blocks, cost, allocations);
    }

    private static Allocation Allocate(Campaign campaign, List<Offer> offers, FlowNetwork network)
    {
        var delivered = 0;
        var cost = 0;
        var rows = new List<Row>();
        foreach (var offer in offers)
        {
            var blocks = network.FlowOf(offer.Edge);
            if (blocks == 0) continue;
            delivered += blocks;
            cost += blocks * offer.Cost;
            rows.Add(new Row(offer.Slot, blocks));
        }
        return new Allocation(campaign, delivered, cost,
            rows.OrderByDescending(row => row.Blocks).ThenBy(row => row.Slot.Screen.Id).ThenBy(row => row.Slot.Daypart).ToArray());
    }
}
