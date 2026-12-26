import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Queue;
import java.util.Set;
import java.util.TreeMap;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int NOTICES_PER_ITERATION = 200_000;
static final int CAMPAIGNS = 40;

static final int MINUTE = 60_000;
static final int DEDUPE_MS = 10 * MINUTE;
static final int JOIN_MS = 15 * MINUTE;

/** Times are in milliseconds. */
record Notice(String id, String bid, int campaign, int at, int arrivedAt, Detail detail) {}

sealed interface Detail {}

record Win(int priceCents) implements Detail {}

record Loss(int reason) implements Detail {}

record Play(int seconds) implements Detail {}

/** One campaign in one minute. */
static final class Sums {
    /** By reason. */
    final int[] losses = new int[4];
    int wins;
    int spendCents;
    int plays;
    int seconds;
    int pairs;
    int pairedCents;
    /** From win to play, summed over the pairs. */
    long delayMs;
}

record Pair(int priceCents, int delayMs) {
    /** Null unless one is a win and the other a play. */
    static Pair of(Notice a, Notice b) {
        if (a.detail() instanceof Win(int priceCents) && b.detail() instanceof Play) return new Pair(priceCents, b.at() - a.at());
        if (a.detail() instanceof Play && b.detail() instanceof Win(int priceCents)) return new Pair(priceCents, a.at() - b.at());
        return null;
    }
}

static final class Pipeline {
    private final Hash hash = new Hash();
    private final int lateness;

    private final Set<String> known = new HashSet<>();
    private final Queue<Notice> knownByArrival = new ArrayDeque<>();
    /** By bid: the half of a pair that came first. */
    private final Map<String, Notice> waiting = new HashMap<>();
    private final Queue<Notice> waitingByArrival = new ArrayDeque<>();

    private final Map<Integer, Map<Integer, Sums>> windows = new HashMap<>();
    /** The minutes before this one are closed. */
    private int firstOpen;

    private int duplicates;
    private int late;
    private final int[] unplayed = new int[CAMPAIGNS];
    private final int[] orphaned = new int[CAMPAIGNS];

    Pipeline(int lateness) {
        this.lateness = lateness;
    }

    void process(Notice notice) {
        forgetIds(notice.arrivedAt() - DEDUPE_MS);
        giveUp(notice.arrivedAt() - JOIN_MS);
        if (!known.add(notice.id())) {
            duplicates++;
            return;
        }
        knownByArrival.add(notice);

        int minute = notice.at() / MINUTE;
        if (minute < firstOpen) {
            late++;
            return;
        }
        count(notice, minute);
        closeBefore((notice.at() - lateness) / MINUTE);
    }

    int finish() {
        closeBefore(Integer.MAX_VALUE);
        hash.add(duplicates);
        hash.add(late);
        hash.add(known.size());
        hash.add(waiting.size());
        for (int campaign = 0; campaign < CAMPAIGNS; campaign++) {
            hash.add(unplayed[campaign]);
            hash.add(orphaned[campaign]);
        }
        return hash.value();
    }

    private void forgetIds(int until) {
        while (!knownByArrival.isEmpty() && knownByArrival.element().arrivedAt() <= until) known.remove(knownByArrival.remove().id());
    }

    private void giveUp(int until) {
        while (!waitingByArrival.isEmpty() && waitingByArrival.element().arrivedAt() <= until) {
            var first = waitingByArrival.remove();
            // It may have found its other half since.
            if (waiting.get(first.bid()) != first) continue;
            waiting.remove(first.bid());
            var abandoned = first.detail() instanceof Win ? unplayed : orphaned;
            abandoned[first.campaign()]++;
        }
    }

    private void count(Notice notice, int minute) {
        var sums = windows.computeIfAbsent(minute, _ -> new HashMap<>()).computeIfAbsent(notice.campaign(), _ -> new Sums());
        switch (notice.detail()) {
            case Win(int priceCents) -> {
                sums.wins++;
                sums.spendCents += priceCents;
            }
            case Loss(int reason) -> {
                sums.losses[reason]++;
                return;
            }
            case Play(int seconds) -> {
                sums.plays++;
                sums.seconds += seconds;
            }
        }
        var other = waiting.get(notice.bid());
        var pair = other == null ? null : Pair.of(notice, other);
        if (pair == null) {
            waiting.put(notice.bid(), notice);
            waitingByArrival.add(notice);
            return;
        }
        waiting.remove(notice.bid());
        sums.pairs++;
        sums.pairedCents += pair.priceCents();
        sums.delayMs += pair.delayMs();
    }

    private void closeBefore(int minute) {
        if (minute <= firstOpen) return;
        firstOpen = minute;
        for (int due : windows.keySet().stream().filter(m -> m < minute).sorted().toList()) hashWindow(due, windows.remove(due));
    }

    private void hashWindow(int minute, Map<Integer, Sums> window) {
        hash.add(minute);
        hash.add(window.size());
        new TreeMap<>(window).forEach((campaign, sums) -> {
            hash.add(campaign);
            hash.add(sums.wins);
            hash.add(sums.spendCents);
            for (int count : sums.losses) hash.add(count);
            hash.add(sums.plays);
            hash.add(sums.seconds);
            hash.add(sums.pairs);
            hash.add(sums.pairedCents);
            hash.add((int) sums.delayMs);
        });
    }
}

/** Draws the bids and the notices that follow from them. */
static final class Sender {
    private static final int[] SECONDS = {10, 15, 20, 30};

    private final Rng rng = new Rng(63);
    private final List<Notice> sent = new ArrayList<>();

    static List<Notice> makeStream() {
        var sender = new Sender();
        int at = 0;
        for (int b = 0; b < 240_000; b++) {
            at += sender.rng.below(60);
            double u = sender.rng.nextFloat();
            sender.sendBid("%08x".formatted(b * 0x9e3779b1), (int) (u * u * CAMPAIGNS), at);
        }
        // The sort is stable, so notices that arrive together keep their order.
        sender.sent.sort(Comparator.comparingInt(Notice::arrivedAt));
        return sender.sent;
    }

    private void sendBid(String bid, int campaign, int at) {
        boolean plays;
        if (rng.below(100) < 35) {
            send("win", bid, campaign, at, new Win(100 + rng.below(900)));
            plays = rng.below(10) != 0;
        } else {
            send("loss", bid, campaign, at, new Loss(rng.below(4)));
            plays = rng.below(200) == 0;
        }
        if (!plays) return;
        int playedAt = at + 1000 + rng.below(240_000);
        send("play", bid, campaign, playedAt, new Play(SECONDS[rng.below(4)]));
    }

    private void send(String kind, String bid, int campaign, int at, Detail detail) {
        var id = bid + "-" + kind;
        int arrivedAt = at + drawDelay();
        sent.add(new Notice(id, bid, campaign, at, arrivedAt, detail));
        if (rng.below(20) != 0) return;
        int longest = rng.below(10) == 0 ? 1_200_000 : 60_000;
        sent.add(new Notice(id, bid, campaign, at, arrivedAt + rng.below(longest), detail));
    }

    private int drawDelay() {
        int kind = rng.below(100);
        if (kind < 80) return rng.below(2000);
        return rng.below(kind < 97 ? 60_000 : 900_000);
    }
}

void main(String[] args) {
    var stream = Sender.makeStream();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int first = rng.below(stream.size() - NOTICES_PER_ITERATION);
        var pipeline = new Pipeline(30_000 + rng.below(90_000));
        for (var notice : stream.subList(first, first + NOTICES_PER_ITERATION)) pipeline.process(notice);
        return pipeline.finish();
    });
}
