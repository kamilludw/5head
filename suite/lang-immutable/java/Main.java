import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.function.Supplier;
import java.util.function.UnaryOperator;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int CAMPAIGNS = 200;
static final int STEPS = 40_000;
static final int STEPS_PER_HASH = 2000;
static final int UNDO_LIMIT = 50;

// Nothing changes a list once it is part of a state.

interface Entry {
    int id();
}

record Creative(int id, int weight, boolean approved) implements Entry {
    Creative withWeight(int weight) {
        return new Creative(id, weight, approved);
    }

    Creative approve() {
        return approved ? this : new Creative(id, weight, true);
    }
}

record LineItem(int id, int bidCents, int impressions, List<Creative> creatives) implements Entry {
    LineItem withBidCents(int bidCents) {
        return new LineItem(id, bidCents, impressions, creatives);
    }

    LineItem withImpressions(int impressions) {
        return new LineItem(id, bidCents, impressions, creatives);
    }

    LineItem withCreatives(List<Creative> creatives) {
        return creatives == this.creatives ? this : new LineItem(id, bidCents, impressions, creatives);
    }
}

record Campaign(int id, String name, int budgetCents, boolean paused, List<LineItem> lineItems) implements Entry {
    Campaign withName(String name) {
        return new Campaign(id, name, budgetCents, paused, lineItems);
    }

    Campaign withBudgetCents(int budgetCents) {
        return new Campaign(id, name, budgetCents, paused, lineItems);
    }

    Campaign withPaused(boolean paused) {
        return paused == this.paused ? this : new Campaign(id, name, budgetCents, paused, lineItems);
    }

    Campaign withLineItems(List<LineItem> lineItems) {
        return lineItems == this.lineItems ? this : new Campaign(id, name, budgetCents, paused, lineItems);
    }
}

record State(int revision, List<Campaign> campaigns) {}

record LineItemPath(int campaign, int lineItem) {}

record CreativePath(LineItemPath lineItem, int creative) {}

sealed interface Action {}

record RenameCampaign(int campaign, String name) implements Action {}

record SetBudget(int campaign, int budgetCents) implements Action {}

record SetPaused(int campaign, boolean paused) implements Action {}

record AddLineItem(int campaign, LineItem lineItem) implements Action {}

record RemoveLineItem(LineItemPath at) implements Action {}

record SetBid(LineItemPath at, int bidCents) implements Action {}

record Deliver(LineItemPath at, int impressions) implements Action {}

record AddCreative(LineItemPath at, Creative creative) implements Action {}

record RemoveCreative(CreativePath at) implements Action {}

record SetWeight(CreativePath at, int weight) implements Action {}

record Approve(CreativePath at) implements Action {}

// Every update gives back what it was given if it has no effect.

static State reduce(State state, Action action) {
    return switch (action) {
        case RenameCampaign(var at, var name) -> updateCampaign(state, at, campaign -> campaign.withName(name));
        case SetBudget(var at, var budgetCents) -> updateCampaign(state, at, campaign -> campaign.withBudgetCents(budgetCents));
        case SetPaused(var at, var paused) -> updateCampaign(state, at, campaign -> campaign.withPaused(paused));
        case AddLineItem(var at, var added) -> updateCampaign(state, at, campaign -> campaign.withLineItems(add(campaign.lineItems(), added)));
        case RemoveLineItem(var at) -> updateCampaign(state, at.campaign(), campaign -> campaign.withLineItems(removeById(campaign.lineItems(), at.lineItem())));
        case SetBid(var at, var bidCents) -> updateLineItem(state, at, lineItem -> lineItem.withBidCents(bidCents));
        case Deliver(var at, var impressions) -> updateLineItem(state, at, lineItem -> lineItem.withImpressions(lineItem.impressions() + impressions));
        case AddCreative(var at, var added) -> updateLineItem(state, at, lineItem -> lineItem.withCreatives(add(lineItem.creatives(), added)));
        case RemoveCreative(var at) -> updateLineItem(state, at.lineItem(), lineItem -> lineItem.withCreatives(removeById(lineItem.creatives(), at.creative())));
        case SetWeight(var at, var weight) -> updateCreative(state, at, creative -> creative.withWeight(weight));
        case Approve(var at) -> updateCreative(state, at, Creative::approve);
    };
}

static State updateCampaign(State state, int id, UnaryOperator<Campaign> update) {
    var campaigns = updateById(state.campaigns(), id, update);
    return campaigns == state.campaigns() ? state : new State(state.revision() + 1, campaigns);
}

static State updateLineItem(State state, LineItemPath at, UnaryOperator<LineItem> update) {
    return updateCampaign(state, at.campaign(), campaign -> campaign.withLineItems(updateById(campaign.lineItems(), at.lineItem(), update)));
}

static State updateCreative(State state, CreativePath at, UnaryOperator<Creative> update) {
    return updateLineItem(state, at.lineItem(), lineItem -> lineItem.withCreatives(updateById(lineItem.creatives(), at.creative(), update)));
}

static <T extends Entry> List<T> updateById(List<T> items, int id, UnaryOperator<T> update) {
    for (int at = 0; at < items.size(); at++) {
        var item = items.get(at);
        if (item.id() != id) continue;
        var next = update.apply(item);
        if (next == item) return items;
        var copy = new ArrayList<>(items);
        copy.set(at, next);
        return copy;
    }
    return items;
}

static <T> List<T> add(List<T> items, T item) {
    var copy = new ArrayList<T>(items.size() + 1);
    copy.addAll(items);
    copy.add(item);
    return copy;
}

/** The last one stays. */
static <T extends Entry> List<T> removeById(List<T> items, int id) {
    if (items.size() == 1) return items;
    var kept = new ArrayList<>(items);
    kept.removeIf(item -> item.id() == id);
    return kept;
}

static final class History {
    /** The oldest first. */
    private final Deque<State> past = new ArrayDeque<>();
    /** The next to redo first. */
    private final Deque<State> future = new ArrayDeque<>();
    private State present;

    History(State first) {
        present = first;
    }

    void dispatch(Action action) {
        var next = reduce(present, action);
        if (next == present) return;
        past.addLast(present);
        if (past.size() > UNDO_LIMIT) past.removeFirst();
        present = next;
        future.clear();
    }

    void undo() {
        if (past.isEmpty()) return;
        future.push(present);
        present = past.removeLast();
    }

    void redo() {
        if (future.isEmpty()) return;
        past.addLast(present);
        present = future.pop();
    }
}

static final class Ids {
    private int last;

    Ids(int last) {
        this.last = last;
    }

    int next() {
        return ++last;
    }
}

static <T> List<T> drawMany(int count, Supplier<T> draw) {
    var items = new ArrayList<T>(count);
    for (int n = 0; n < count; n++) items.add(draw.get());
    return items;
}

// Arguments are evaluated from left to right, which is the order of the draws.

static State drawFirstState(Rng rng, Ids ids) {
    return new State(0, drawMany(CAMPAIGNS, () -> drawCampaign(rng, ids)));
}

static Campaign drawCampaign(Rng rng, Ids ids) {
    int id = ids.next();
    return new Campaign(id, "Campaign " + id, 1000 * (1 + rng.below(500)), false, drawMany(4 + rng.below(9), () -> drawLineItem(rng, ids)));
}

static LineItem drawLineItem(Rng rng, Ids ids) {
    return new LineItem(ids.next(), 100 + rng.below(900), 0, drawMany(1 + rng.below(6), () ->
            new Creative(ids.next(), 1 + rng.below(10), rng.below(2) == 1)));
}

static Creative drawNewCreative(Rng rng, Ids ids) {
    return new Creative(ids.next(), 1 + rng.below(10), false);
}

static <T> T pick(Rng rng, List<T> items) {
    return items.get(rng.below(items.size()));
}

static Action drawAction(Rng rng, State state, Ids ids) {
    var campaign = pick(rng, state.campaigns());
    var lineItem = pick(rng, campaign.lineItems());
    var creative = pick(rng, lineItem.creatives());
    var inLineItem = new LineItemPath(campaign.id(), lineItem.id());
    var inCreative = new CreativePath(inLineItem, creative.id());
    return switch (rng.below(11)) {
        case 0 -> new RenameCampaign(campaign.id(), "Campaign " + rng.below(1000));
        case 1 -> new SetBudget(campaign.id(), 1000 * (1 + rng.below(500)));
        case 2 -> new SetPaused(campaign.id(), rng.below(2) == 1);
        case 3 -> new AddLineItem(campaign.id(), new LineItem(ids.next(), 100 + rng.below(900), 0, List.of(drawNewCreative(rng, ids))));
        case 4 -> new RemoveLineItem(inLineItem);
        case 5 -> new SetBid(inLineItem, 100 + rng.below(900));
        case 6 -> new Deliver(inLineItem, 1 + rng.below(1000));
        case 7 -> new AddCreative(inLineItem, drawNewCreative(rng, ids));
        case 8 -> new RemoveCreative(inCreative);
        case 9 -> new SetWeight(inCreative, 1 + rng.below(10));
        default -> new Approve(inCreative);
    };
}

static void hashState(Hash hash, State state) {
    hash.add(state.revision());
    for (var campaign : state.campaigns()) {
        hash.add(campaign.id());
        hash.addString(campaign.name());
        hash.add(campaign.budgetCents());
        hash.add(campaign.paused() ? 1 : 0);
        hash.add(campaign.lineItems().size());
        for (var lineItem : campaign.lineItems()) {
            hash.add(lineItem.id());
            hash.add(lineItem.bidCents());
            hash.add(lineItem.impressions());
            hash.add(lineItem.creatives().size());
            hash.add(lineItem.creatives().stream().filter(Creative::approved).mapToInt(Creative::weight).sum());
        }
    }
}

static void hashTotals(Hash hash, State state) {
    hash.add(state.revision());
    hash.add(state.campaigns().stream().mapToInt(Campaign::budgetCents).sum());
    hash.add(state.campaigns().stream().flatMap(campaign -> campaign.lineItems().stream()).mapToInt(LineItem::impressions).sum());
}

void main(String[] args) {
    var setupIds = new Ids(0);
    var first = drawFirstState(new Rng(5), setupIds);

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var ids = new Ids(setupIds.last);
        var history = new History(first);
        var hash = new Hash();
        for (int step = 1; step <= STEPS; step++) {
            if (rng.below(50) == 0) {
                int undos = 1 + rng.below(60);
                int redos = rng.below(undos + 1);
                for (int n = 0; n < undos; n++) history.undo();
                for (int n = 0; n < redos; n++) history.redo();
            } else {
                history.dispatch(drawAction(rng, history.present, ids));
            }
            if (step % STEPS_PER_HASH == 0) hashState(hash, history.present);
        }
        for (var state : history.past) hashTotals(hash, state);
        return hash.value();
    });
}
