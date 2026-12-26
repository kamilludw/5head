using System.Collections.Immutable;
using FiveHead;
using static Action;

const int Steps = 40_000;
const int StepsPerHash = 2000;

var setupIds = new Ids(0);
var first = Draw.FirstState(new Rng(5), setupIds);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var ids = new Ids(setupIds.Last);
    var history = new History(first);
    var hash = new Hash();
    for (var step = 1; step <= Steps; step++)
    {
        if (rng.Below(50) == 0)
        {
            var undos = 1 + rng.Below(60);
            var redos = rng.Below(undos + 1);
            for (var n = 0; n < undos; n++) history.Undo();
            for (var n = 0; n < redos; n++) history.Redo();
        }
        else
        {
            history.Dispatch(Draw.Action(rng, history.Present, ids));
        }
        if (step % StepsPerHash == 0) HashState(hash, history.Present);
    }
    foreach (var state in history.Past) HashTotals(hash, state);
    return hash.Value;
});

static void HashState(Hash hash, State state)
{
    hash.AddInt(state.Revision);
    foreach (var campaign in state.Campaigns)
    {
        hash.AddInt(campaign.Id);
        hash.AddString(campaign.Name);
        hash.AddInt(campaign.BudgetCents);
        hash.AddInt(campaign.Paused ? 1 : 0);
        hash.AddInt(campaign.LineItems.Length);
        foreach (var lineItem in campaign.LineItems)
        {
            hash.AddInt(lineItem.Id);
            hash.AddInt(lineItem.BidCents);
            hash.AddInt(lineItem.Impressions);
            hash.AddInt(lineItem.Creatives.Length);
            hash.AddInt(lineItem.Creatives.Sum(creative => creative.Approved ? creative.Weight : 0));
        }
    }
}

static void HashTotals(Hash hash, State state)
{
    hash.AddInt(state.Revision);
    hash.AddInt(state.Campaigns.Sum(campaign => campaign.BudgetCents));
    hash.AddInt(state.Campaigns.Sum(campaign => campaign.LineItems.Sum(lineItem => lineItem.Impressions)));
}

internal interface IEntry
{
    int Id { get; }
}

internal sealed record Creative(int Id, int Weight, bool Approved) : IEntry;

internal sealed record LineItem(int Id, int BidCents, int Impressions, ImmutableArray<Creative> Creatives) : IEntry;

internal sealed record Campaign(int Id, string Name, int BudgetCents, bool Paused, ImmutableArray<LineItem> LineItems) : IEntry;

internal sealed record State(int Revision, ImmutableArray<Campaign> Campaigns);

internal readonly record struct LineItemPath(int Campaign, int LineItem);

internal readonly record struct CreativePath(LineItemPath LineItem, int Creative);

internal abstract record Action
{
    public sealed record RenameCampaign(int Campaign, string Name) : Action;
    public sealed record SetBudget(int Campaign, int BudgetCents) : Action;
    public sealed record SetPaused(int Campaign, bool Paused) : Action;
    public sealed record AddLineItem(int Campaign, LineItem LineItem) : Action;
    public sealed record RemoveLineItem(LineItemPath At) : Action;
    public sealed record SetBid(LineItemPath At, int BidCents) : Action;
    public sealed record Deliver(LineItemPath At, int Impressions) : Action;
    public sealed record AddCreative(LineItemPath At, Creative Creative) : Action;
    public sealed record RemoveCreative(CreativePath At) : Action;
    public sealed record SetWeight(CreativePath At, int Weight) : Action;
    public sealed record Approve(CreativePath At) : Action;
}

/// <summary>Every update gives back what it was given if it has no effect.</summary>
internal static class Reducer
{
    public static State Reduce(State state, Action action) => action switch
    {
        RenameCampaign(var at, var name) => UpdateCampaign(state, at, campaign => campaign with { Name = name }),
        SetBudget(var at, var budgetCents) => UpdateCampaign(state, at, campaign => campaign with { BudgetCents = budgetCents }),
        SetPaused(var at, var paused) => UpdateCampaign(state, at, campaign => campaign.Paused == paused ? campaign : campaign with { Paused = paused }),
        AddLineItem(var at, var added) => UpdateCampaign(state, at, campaign => campaign with { LineItems = campaign.LineItems.Add(added) }),
        RemoveLineItem(var at) => UpdateCampaign(state, at.Campaign, campaign => campaign.LineItems.Length == 1 ? campaign : campaign with { LineItems = RemoveById(campaign.LineItems, at.LineItem) }),
        SetBid(var at, var bidCents) => UpdateLineItem(state, at, lineItem => lineItem with { BidCents = bidCents }),
        Deliver(var at, var impressions) => UpdateLineItem(state, at, lineItem => lineItem with { Impressions = lineItem.Impressions + impressions }),
        AddCreative(var at, var added) => UpdateLineItem(state, at, lineItem => lineItem with { Creatives = lineItem.Creatives.Add(added) }),
        RemoveCreative(var at) => UpdateLineItem(state, at.LineItem, lineItem => lineItem.Creatives.Length == 1 ? lineItem : lineItem with { Creatives = RemoveById(lineItem.Creatives, at.Creative) }),
        SetWeight(var at, var weight) => UpdateCreative(state, at, creative => creative with { Weight = weight }),
        Approve(var at) => UpdateCreative(state, at, creative => creative.Approved ? creative : creative with { Approved = true }),
        _ => throw new ArgumentException($"unknown action {action}", nameof(action)),
    };

    private static State UpdateCampaign(State state, int id, Func<Campaign, Campaign> update)
    {
        var campaigns = UpdateById(state.Campaigns, id, update);
        return campaigns == state.Campaigns ? state : new State(state.Revision + 1, campaigns);
    }

    private static State UpdateLineItem(State state, LineItemPath at, Func<LineItem, LineItem> update) =>
        UpdateCampaign(state, at.Campaign, campaign =>
        {
            var lineItems = UpdateById(campaign.LineItems, at.LineItem, update);
            return lineItems == campaign.LineItems ? campaign : campaign with { LineItems = lineItems };
        });

    private static State UpdateCreative(State state, CreativePath at, Func<Creative, Creative> update) =>
        UpdateLineItem(state, at.LineItem, lineItem =>
        {
            var creatives = UpdateById(lineItem.Creatives, at.Creative, update);
            return creatives == lineItem.Creatives ? lineItem : lineItem with { Creatives = creatives };
        });

    private static ImmutableArray<T> UpdateById<T>(ImmutableArray<T> items, int id, Func<T, T> update) where T : class, IEntry
    {
        for (var at = 0; at < items.Length; at++)
        {
            if (items[at].Id != id) continue;
            var next = update(items[at]);
            return ReferenceEquals(next, items[at]) ? items : items.SetItem(at, next);
        }
        return items;
    }

    private static ImmutableArray<T> RemoveById<T>(ImmutableArray<T> items, int id) where T : IEntry => items.RemoveAll(item => item.Id == id);
}

internal sealed class History(State present)
{
    private const int UndoLimit = 50;

    private readonly List<State> past = [];
    private readonly Stack<State> future = new();

    /// <summary>The oldest first.</summary>
    public IReadOnlyList<State> Past => past;

    public State Present { get; private set; } = present;

    public void Dispatch(Action action)
    {
        var next = Reducer.Reduce(Present, action);
        if (ReferenceEquals(next, Present)) return;
        past.Add(Present);
        if (past.Count > UndoLimit) past.RemoveAt(0);
        Present = next;
        future.Clear();
    }

    public void Undo()
    {
        if (past.Count == 0) return;
        future.Push(Present);
        Present = past[^1];
        past.RemoveAt(past.Count - 1);
    }

    public void Redo()
    {
        if (!future.TryPop(out var next)) return;
        past.Add(Present);
        Present = next;
    }
}

internal sealed class Ids(int last)
{
    public int Last { get; private set; } = last;

    public int Next() => ++Last;
}

// Arguments are evaluated from left to right, which is the order of the draws.
internal static class Draw
{
    private const int CampaignCount = 200;

    public static State FirstState(Rng rng, Ids ids) => new(0, Many(CampaignCount, () =>
    {
        var id = ids.Next();
        return new Campaign(id, $"Campaign {id}", 1000 * (1 + rng.Below(500)), false, Many(4 + rng.Below(9), () =>
            new LineItem(ids.Next(), 100 + rng.Below(900), 0, Many(1 + rng.Below(6), () =>
                new Creative(ids.Next(), 1 + rng.Below(10), rng.Below(2) == 1)))));
    }));

    public static Action Action(Rng rng, State state, Ids ids)
    {
        var campaign = Pick(rng, state.Campaigns);
        var lineItem = Pick(rng, campaign.LineItems);
        var creative = Pick(rng, lineItem.Creatives);
        var inLineItem = new LineItemPath(campaign.Id, lineItem.Id);
        var inCreative = new CreativePath(inLineItem, creative.Id);
        return rng.Below(11) switch
        {
            0 => new RenameCampaign(campaign.Id, $"Campaign {rng.Below(1000)}"),
            1 => new SetBudget(campaign.Id, 1000 * (1 + rng.Below(500))),
            2 => new SetPaused(campaign.Id, rng.Below(2) == 1),
            3 => new AddLineItem(campaign.Id, new LineItem(ids.Next(), 100 + rng.Below(900), 0, [NewCreative(rng, ids)])),
            4 => new RemoveLineItem(inLineItem),
            5 => new SetBid(inLineItem, 100 + rng.Below(900)),
            6 => new Deliver(inLineItem, 1 + rng.Below(1000)),
            7 => new AddCreative(inLineItem, NewCreative(rng, ids)),
            8 => new RemoveCreative(inCreative),
            9 => new SetWeight(inCreative, 1 + rng.Below(10)),
            _ => new Approve(inCreative),
        };
    }

    private static Creative NewCreative(Rng rng, Ids ids) => new(ids.Next(), 1 + rng.Below(10), false);

    private static T Pick<T>(Rng rng, ImmutableArray<T> items) => items[rng.Below(items.Length)];

    private static ImmutableArray<T> Many<T>(int count, Func<T> draw)
    {
        var items = ImmutableArray.CreateBuilder<T>(count);
        for (var n = 0; n < count; n++) items.Add(draw());
        return items.MoveToImmutable();
    }
}
