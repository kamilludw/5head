import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Predicate;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final Comparator<Account> BIGGEST_SPENDER_FIRST = Comparator.comparingLong((Account account) -> account.spentCents).reversed().thenComparingInt(account -> account.id);

sealed interface Event {
    /** In seconds. */
    int at();
}

record AccountOpened(int at, int account, String name, long creditCents) implements Event {}
record CampaignCreated(int at, int campaign, int account, String name, long budgetCents) implements Event {}
record Deposited(int at, int account, long cents) implements Event {}
record Paused(int at, int campaign) implements Event {}
record Resumed(int at, int campaign) implements Event {}
record BudgetMoved(int at, int from, int to, long cents) implements Event {}
record Refunded(int at, int campaign, long cents) implements Event {}
record Played(int at, int campaign, int screen, long cents, int impressions) implements Event {}

static final class Account {
    final int id;
    final String name;
    final long creditCents;
    long balanceCents;
    long spentCents;
    final List<Integer> campaigns;

    Account(int id, String name, long creditCents) {
        this.id = id;
        this.name = name;
        this.creditCents = creditCents;
        campaigns = new ArrayList<>();
    }

    Account(Account other) {
        id = other.id;
        name = other.name;
        creditCents = other.creditCents;
        balanceCents = other.balanceCents;
        spentCents = other.spentCents;
        campaigns = new ArrayList<>(other.campaigns);
    }
}

static final class Campaign {
    final int id;
    final int account;
    final String name;
    long budgetCents;
    long spentCents;
    int impressions;
    int plays;
    int refused;
    int lastPlayAt;
    int lastScreen;
    /** 0 if it is not paused; no event has that time. */
    int pausedAt;
    int pausedSeconds;

    Campaign(int id, int account, String name, long budgetCents) {
        this.id = id;
        this.account = account;
        this.name = name;
        this.budgetCents = budgetCents;
    }

    Campaign(Campaign other) {
        id = other.id;
        account = other.account;
        name = other.name;
        budgetCents = other.budgetCents;
        spentCents = other.spentCents;
        impressions = other.impressions;
        plays = other.plays;
        refused = other.refused;
        lastPlayAt = other.lastPlayAt;
        lastScreen = other.lastScreen;
        pausedAt = other.pausedAt;
        pausedSeconds = other.pausedSeconds;
    }

    boolean isPaused() {
        return pausedAt != 0;
    }

    void addTo(Hash hash) {
        hash.add(id);
        hash.add(account);
        hash.addString(name);
        hash.add((int) budgetCents);
        hash.add((int) spentCents);
        for (int n : new int[] {impressions, plays, refused, lastPlayAt, lastScreen, pausedAt, pausedSeconds}) hash.add(n);
    }
}

static final class State {
    final Map<Integer, Account> accounts;
    final Map<Integer, Campaign> campaigns;
    int ignored;

    State() {
        accounts = new HashMap<>();
        campaigns = new HashMap<>();
    }

    /** A deep copy. */
    State(State other) {
        accounts = HashMap.newHashMap(other.accounts.size());
        campaigns = HashMap.newHashMap(other.campaigns.size());
        other.accounts.forEach((id, account) -> accounts.put(id, new Account(account)));
        other.campaigns.forEach((id, campaign) -> campaigns.put(id, new Campaign(campaign)));
        ignored = other.ignored;
    }

    void apply(Event event) {
        switch (event) {
            case AccountOpened(_, int id, var name, long creditCents) -> accounts.put(id, new Account(id, name, creditCents));
            case CampaignCreated(_, int id, int account, var name, long budgetCents) -> {
                campaigns.put(id, new Campaign(id, account, name, budgetCents));
                accounts.get(account).campaigns.add(id);
            }
            case Deposited(_, int account, long cents) -> accounts.get(account).balanceCents += cents;
            case Paused(int at, int campaign) -> pause(campaigns.get(campaign), at);
            case Resumed(int at, int campaign) -> resume(campaigns.get(campaign), at);
            case BudgetMoved(_, int from, int to, long cents) -> moveBudget(campaigns.get(from), campaigns.get(to), cents);
            case Refunded(_, int campaign, long cents) -> refund(campaigns.get(campaign), cents);
            case Played played -> play(campaigns.get(played.campaign), played);
        }
    }

    private void pause(Campaign campaign, int at) {
        if (campaign.isPaused()) ignored++;
        else campaign.pausedAt = at;
    }

    private void resume(Campaign campaign, int at) {
        if (!campaign.isPaused()) {
            ignored++;
            return;
        }
        campaign.pausedSeconds += at - campaign.pausedAt;
        campaign.pausedAt = 0;
    }

    private static void moveBudget(Campaign from, Campaign to, long wanted) {
        long cents = Math.min(wanted, from.budgetCents - from.spentCents);
        from.budgetCents -= cents;
        to.budgetCents += cents;
    }

    private void refund(Campaign campaign, long wanted) {
        var account = accounts.get(campaign.account);
        long cents = Math.min(wanted, campaign.spentCents);
        campaign.spentCents -= cents;
        account.spentCents -= cents;
        account.balanceCents += cents;
    }

    private void play(Campaign campaign, Played played) {
        var account = accounts.get(campaign.account);
        boolean isOverBudget = campaign.spentCents + played.cents > campaign.budgetCents;
        if (campaign.isPaused() || isOverBudget || account.balanceCents - played.cents < -account.creditCents) {
            campaign.refused++;
            return;
        }
        campaign.spentCents += played.cents;
        campaign.impressions += played.impressions;
        campaign.plays++;
        campaign.lastPlayAt = played.at;
        campaign.lastScreen = played.screen;
        account.spentCents += played.cents;
        account.balanceCents -= played.cents;
    }

    int drawAccount(Rng rng) {
        return 1 + rng.below(accounts.size());
    }

    int drawCampaign(Rng rng) {
        return 1 + rng.below(campaigns.size());
    }

    void addTo(Hash hash, Rng rng) {
        long balance = 0;
        long spent = 0;
        for (var account : accounts.values()) {
            balance += account.balanceCents;
            spent += account.spentCents;
        }
        long budget = 0;
        long impressions = 0;
        long plays = 0;
        long refused = 0;
        long pausedSeconds = 0;
        for (var campaign : campaigns.values()) {
            budget += campaign.budgetCents;
            impressions += campaign.impressions;
            plays += campaign.plays;
            refused += campaign.refused;
            pausedSeconds += campaign.pausedSeconds;
        }
        for (long n : new long[] {accounts.size(), campaigns.size(), ignored, balance, spent, budget, impressions, plays, refused, pausedSeconds}) hash.add((int) n);

        accounts.values().stream().sorted(BIGGEST_SPENDER_FIRST).limit(5).forEach(account -> {
            hash.add(account.id);
            hash.addString(account.name);
            hash.add((int) account.spentCents);
            hash.add(account.campaigns.size());
        });
        if (campaigns.isEmpty()) return;
        for (int n = 0; n < 100; n++) campaigns.get(drawCampaign(rng)).addTo(hash);
    }
}

/** What could happen next. Arguments are evaluated from left to right, which is the order of the draws. */
interface Draw {
    Event next(Rng rng, State state, int at);

    static Event openedAccount(Rng rng, State state, int at) {
        int id = state.accounts.size() + 1;
        return new AccountOpened(at, id, "account " + id, rng.below(50_000));
    }

    static Event createdCampaign(Rng rng, State state, int at) {
        int id = state.campaigns.size() + 1;
        return new CampaignCreated(at, id, state.drawAccount(rng), "campaign " + id, 2000 + rng.below(10_000));
    }

    static Event any(Rng rng, State state, int at) {
        int k = rng.below(1000);
        if (k < 5) return openedAccount(rng, state, at);
        if (k < 30) return createdCampaign(rng, state, at);
        if (k < 70) return new Deposited(at, state.drawAccount(rng), 1000 + rng.below(6000));
        int campaign = state.drawCampaign(rng);
        if (k < 80) return new Paused(at, campaign);
        if (k < 100) return new Resumed(at, campaign);
        if (k < 120) {
            var siblings = state.accounts.get(state.campaigns.get(campaign).account).campaigns;
            return new BudgetMoved(at, campaign, siblings.get(rng.below(siblings.size())), 1 + rng.below(3000));
        }
        if (k < 140) return new Refunded(at, campaign, 1 + rng.below(500));
        return new Played(at, campaign, 1 + rng.below(100_000), 1 + rng.below(300), 1 + rng.below(200));
    }
}

static final class EventStore {
    private static final int SNAPSHOT_EVERY = 40_000;

    /** The state after the first {@code events} events. */
    private record Snapshot(int events, State state) {}

    private final State live = new State();
    private final List<Event> log = new ArrayList<>();
    private final List<Snapshot> snapshots = new ArrayList<>(List.of(new Snapshot(0, new State())));

    int lastAt() {
        return log.isEmpty() ? 0 : log.getLast().at();
    }

    /** Makes the next event from the live state. */
    void appendNext(Rng rng, Draw draw) {
        var event = draw.next(rng, live, lastAt() + 1 + rng.below(20));
        log.add(event);
        live.apply(event);
        if (log.size() % SNAPSHOT_EVERY == 0) snapshots.add(new Snapshot(log.size(), new State(live)));
    }

    State stateAt(int time) {
        int end = countLeading(log, event -> event.at() <= time);
        var from = snapshots.get(countLeading(snapshots, snapshot -> snapshot.events <= end) - 1);
        var state = new State(from.state);
        for (var event : log.subList(from.events, end)) state.apply(event);
        return state;
    }

    /** How many items pass a test that all after the first failure fail too, by binary search. */
    private static <T> int countLeading(List<T> items, Predicate<T> test) {
        int low = 0;
        int high = items.size();
        while (low < high) {
            int middle = (low + high) / 2;
            if (test.test(items.get(middle))) low = middle + 1;
            else high = middle;
        }
        return low;
    }
}

void main(String[] args) {
    var store = new EventStore();
    var setup = new Rng(1);
    store.appendNext(setup, Draw::openedAccount);
    store.appendNext(setup, Draw::createdCampaign);
    for (int n = 2; n < 400_000; n++) store.appendNext(setup, Draw::any);

    Bench.run(args, i -> {
        var rng = new Rng(i + 10);
        var hash = new Hash();
        for (int n = 0; n < 2000; n++) store.appendNext(rng, Draw::any);
        for (int n = 0; n < 30; n++) store.stateAt(rng.below(store.lastAt() + 1)).addTo(hash, rng);
        return hash.value();
    });
}
