using FiveHead;

var store = new EventStore();
var setup = new Rng(1);
store.AppendNext(setup, Draw.OpenedAccount);
store.AppendNext(setup, Draw.CreatedCampaign);
for (var n = 2; n < 400_000; n++) store.AppendNext(setup, Draw.Any);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i + 10);
    var hash = new Hash();
    for (var n = 0; n < 2000; n++) store.AppendNext(rng, Draw.Any);
    for (var n = 0; n < 30; n++) HashState(hash, store.StateAt(rng.Below(store.LastAt + 1)), rng);
    return hash.Value;
});

static void HashState(Hash hash, State state, Rng rng)
{
    var (balance, spent) = (0L, 0L);
    foreach (var account in state.Accounts.Values)
    {
        balance += account.BalanceCents;
        spent += account.SpentCents;
    }
    var (budget, impressions, plays, refused, pausedSeconds) = (0L, 0L, 0L, 0L, 0L);
    foreach (var campaign in state.Campaigns.Values)
    {
        budget += campaign.BudgetCents;
        impressions += campaign.Impressions;
        plays += campaign.Plays;
        refused += campaign.Refused;
        pausedSeconds += campaign.PausedSeconds;
    }
    foreach (var n in (ReadOnlySpan<long>)[state.Accounts.Count, state.Campaigns.Count, state.Ignored, balance, spent, budget, impressions, plays, refused, pausedSeconds])
        hash.AddInt(n);

    var accounts = state.Accounts.Values.ToList();
    accounts.Sort((a, b) => a.SpentCents != b.SpentCents ? b.SpentCents.CompareTo(a.SpentCents) : a.Id.CompareTo(b.Id));
    foreach (var account in accounts.Take(5))
    {
        hash.AddInt(account.Id);
        hash.AddString(account.Name);
        hash.AddInt(account.SpentCents);
        hash.AddInt(account.Campaigns.Count);
    }
    if (state.Campaigns.Count == 0) return;
    for (var n = 0; n < 100; n++) HashCampaign(hash, state.Campaigns[Draw.Campaign(rng, state)]);
}

static void HashCampaign(Hash hash, Campaign c)
{
    hash.AddInt(c.Id);
    hash.AddInt(c.Account);
    hash.AddString(c.Name);
    foreach (var n in (ReadOnlySpan<long>)[c.BudgetCents, c.SpentCents, c.Impressions, c.Plays, c.Refused, c.LastPlayAt, c.LastScreen, c.PausedAt ?? 0, c.PausedSeconds])
        hash.AddInt(n);
}

/// <param name="At">In seconds.</param>
internal abstract record Event(int At);

internal sealed record AccountOpened(int At, int Account, string Name, long CreditCents) : Event(At);
internal sealed record CampaignCreated(int At, int Campaign, int Account, string Name, long BudgetCents) : Event(At);
internal sealed record Deposited(int At, int Account, long Cents) : Event(At);
internal sealed record Paused(int At, int Campaign) : Event(At);
internal sealed record Resumed(int At, int Campaign) : Event(At);
internal sealed record BudgetMoved(int At, int From, int To, long Cents) : Event(At);
internal sealed record Refunded(int At, int Campaign, long Cents) : Event(At);
internal sealed record Played(int At, int Campaign, int Screen, long Cents, int Impressions) : Event(At);

internal sealed record Account(int Id, string Name, long CreditCents)
{
    public long BalanceCents { get; set; }
    public long SpentCents { get; set; }
    public List<int> Campaigns { get; init; } = [];
}

internal sealed record Campaign(int Id, int Account, string Name)
{
    public long BudgetCents { get; set; }
    public long SpentCents { get; set; }
    public int Impressions { get; set; }
    public int Plays { get; set; }
    public int Refused { get; set; }
    public int LastPlayAt { get; set; }
    public int LastScreen { get; set; }
    public int? PausedAt { get; set; }
    public int PausedSeconds { get; set; }
}

internal sealed class State
{
    public Dictionary<int, Account> Accounts { get; private init; } = [];
    public Dictionary<int, Campaign> Campaigns { get; private init; } = [];
    public int Ignored { get; private set; }

    public State Copy() => new()
    {
        Accounts = Accounts.ToDictionary(entry => entry.Key, entry => entry.Value with { Campaigns = [.. entry.Value.Campaigns] }),
        Campaigns = Campaigns.ToDictionary(entry => entry.Key, entry => entry.Value with { }),
        Ignored = Ignored,
    };

    public void Apply(Event next)
    {
        switch (next)
        {
            case AccountOpened e:
                Accounts.Add(e.Account, new Account(e.Account, e.Name, e.CreditCents));
                break;
            case CampaignCreated e:
                Campaigns.Add(e.Campaign, new Campaign(e.Campaign, e.Account, e.Name) { BudgetCents = e.BudgetCents });
                Accounts[e.Account].Campaigns.Add(e.Campaign);
                break;
            case Deposited e:
                Accounts[e.Account].BalanceCents += e.Cents;
                break;
            case Paused e:
                Pause(Campaigns[e.Campaign], e.At);
                break;
            case Resumed e:
                Resume(Campaigns[e.Campaign], e.At);
                break;
            case BudgetMoved e:
                MoveBudget(Campaigns[e.From], Campaigns[e.To], e.Cents);
                break;
            case Refunded e:
                Refund(Campaigns[e.Campaign], e.Cents);
                break;
            case Played e:
                Play(Campaigns[e.Campaign], e);
                break;
            default:
                throw new ArgumentException($"unknown event {next}", nameof(next));
        }
    }

    private void Pause(Campaign campaign, int at)
    {
        if (campaign.PausedAt is null) campaign.PausedAt = at;
        else Ignored++;
    }

    private void Resume(Campaign campaign, int at)
    {
        if (campaign.PausedAt is not { } since)
        {
            Ignored++;
            return;
        }
        campaign.PausedSeconds += at - since;
        campaign.PausedAt = null;
    }

    private static void MoveBudget(Campaign from, Campaign to, long wanted)
    {
        var cents = Math.Min(wanted, from.BudgetCents - from.SpentCents);
        from.BudgetCents -= cents;
        to.BudgetCents += cents;
    }

    private void Refund(Campaign campaign, long wanted)
    {
        var account = Accounts[campaign.Account];
        var cents = Math.Min(wanted, campaign.SpentCents);
        campaign.SpentCents -= cents;
        account.SpentCents -= cents;
        account.BalanceCents += cents;
    }

    private void Play(Campaign campaign, Played play)
    {
        var account = Accounts[campaign.Account];
        var isOverBudget = campaign.SpentCents + play.Cents > campaign.BudgetCents;
        if (campaign.PausedAt is not null || isOverBudget || account.BalanceCents - play.Cents < -account.CreditCents)
        {
            campaign.Refused++;
            return;
        }
        campaign.SpentCents += play.Cents;
        campaign.Impressions += play.Impressions;
        campaign.Plays++;
        campaign.LastPlayAt = play.At;
        campaign.LastScreen = play.Screen;
        account.SpentCents += play.Cents;
        account.BalanceCents -= play.Cents;
    }
}

internal sealed class EventStore
{
    private const int SnapshotEvery = 40_000;

    /// <summary>The state after the first <paramref name="Events"/> events.</summary>
    private sealed record Snapshot(int Events, State State);

    private readonly State live = new();
    private readonly List<Event> log = [];
    private readonly List<Snapshot> snapshots = [new(0, new State())];

    public int LastAt => log.Count == 0 ? 0 : log[^1].At;

    /// <summary>Makes the next event from the live state.</summary>
    public void AppendNext(Rng rng, Func<Rng, State, int, Event> draw)
    {
        var next = draw(rng, live, LastAt + 1 + rng.Below(20));
        log.Add(next);
        live.Apply(next);
        if (log.Count % SnapshotEvery == 0) snapshots.Add(new Snapshot(log.Count, live.Copy()));
    }

    public State StateAt(int time)
    {
        var end = CountLeading(log, entry => entry.At <= time);
        var from = snapshots[CountLeading(snapshots, snapshot => snapshot.Events <= end) - 1];
        var state = from.State.Copy();
        for (var n = from.Events; n < end; n++) state.Apply(log[n]);
        return state;
    }

    /// <summary>How many items pass a test that all after the first failure fail too, by binary search.</summary>
    private static int CountLeading<T>(List<T> items, Func<T, bool> test)
    {
        var (low, high) = (0, items.Count);
        while (low < high)
        {
            var middle = (low + high) / 2;
            if (test(items[middle])) low = middle + 1;
            else high = middle;
        }
        return low;
    }
}

/// <summary>Draws what could happen next at a given time. Arguments are evaluated from left to right, which is the order of the draws.</summary>
internal static class Draw
{
    public static int Campaign(Rng rng, State state) => 1 + rng.Below(state.Campaigns.Count);

    private static int Account(Rng rng, State state) => 1 + rng.Below(state.Accounts.Count);

    public static Event OpenedAccount(Rng rng, State state, int at)
    {
        var id = state.Accounts.Count + 1;
        return new AccountOpened(at, id, $"account {id}", rng.Below(50_000));
    }

    public static Event CreatedCampaign(Rng rng, State state, int at)
    {
        var id = state.Campaigns.Count + 1;
        return new CampaignCreated(at, id, Account(rng, state), $"campaign {id}", 2000 + rng.Below(10_000));
    }

    public static Event Any(Rng rng, State state, int at) => rng.Below(1000) switch
    {
        < 5 => OpenedAccount(rng, state, at),
        < 30 => CreatedCampaign(rng, state, at),
        < 70 => new Deposited(at, Account(rng, state), 1000 + rng.Below(6000)),
        < 80 => new Paused(at, Campaign(rng, state)),
        < 100 => new Resumed(at, Campaign(rng, state)),
        < 120 => MovedBudget(rng, state, at),
        < 140 => new Refunded(at, Campaign(rng, state), 1 + rng.Below(500)),
        _ => new Played(at, Campaign(rng, state), 1 + rng.Below(100_000), 1 + rng.Below(300), 1 + rng.Below(200)),
    };

    private static BudgetMoved MovedBudget(Rng rng, State state, int at)
    {
        var from = Campaign(rng, state);
        var siblings = state.Accounts[state.Campaigns[from].Account].Campaigns;
        return new BudgetMoved(at, from, siblings[rng.Below(siblings.Count)], 1 + rng.Below(3000));
    }
}
