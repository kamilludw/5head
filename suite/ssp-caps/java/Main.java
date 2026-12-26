import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int DEVICES = 2000;
static final int CAMPAIGNS = 60;
static final int REQUESTS = 100_000;

static final int HOUR = 3600;
static final int DAY = 86_400;
static final int SWEEP_SECONDS = 7200;
/** As an unsigned number, 2^32 - 1. */
static final int NONE = -1;

static final class Campaign {
    final int perHour;
    final int perDay;
    int served;
    int refusedByHour;
    int refusedByDay;

    Campaign(Rng rng) {
        perHour = 1 + rng.below(3);
        perDay = perHour + rng.below(6);
    }
}

enum Verdict { FREE, HOUR_REACHED, DAY_REACHED }

/** When one campaign was shown to one device within the last day, oldest first. */
static final class Servings {
    private final Deque<Integer> times = new ArrayDeque<>();

    void add(int now) {
        times.addLast(now);
    }

    int size() {
        return times.size();
    }

    /** Forgets what is older than a day and returns how many that were. */
    int expire(int now) {
        int before = times.size();
        while (!times.isEmpty() && times.getFirst() <= now - DAY) times.removeFirst();
        return before - times.size();
    }

    int countLastHour(int now) {
        int count = 0;
        for (int time : times.reversed()) {
            if (time <= now - HOUR) break;
            count++;
        }
        return count;
    }
}

record Swept(int dropped, int devices, int entries) {}

static final class Caps {
    private final List<Campaign> campaigns;
    private final Map<String, Map<Integer, Servings>> devices = new HashMap<>();

    Caps(List<Campaign> campaigns) {
        this.campaigns = campaigns;
    }

    /** Serves the first candidate that is under its caps, or {@code NONE}. */
    int serve(String device, int[] candidates, int now) {
        for (int id : candidates) {
            var campaign = campaigns.get(id);
            switch (check(device, id, now)) {
                case FREE -> {
                    devices.computeIfAbsent(device, _ -> new HashMap<>()).computeIfAbsent(id, _ -> new Servings()).add(now);
                    campaign.served++;
                    return id;
                }
                case HOUR_REACHED -> campaign.refusedByHour++;
                case DAY_REACHED -> campaign.refusedByDay++;
            }
        }
        return NONE;
    }

    private Verdict check(String device, int id, int now) {
        var servings = devices.getOrDefault(device, Map.of()).get(id);
        if (servings == null) return Verdict.FREE;
        servings.expire(now);
        var campaign = campaigns.get(id);
        if (servings.size() >= campaign.perDay) return Verdict.DAY_REACHED;
        return servings.countLastHour(now) >= campaign.perHour ? Verdict.HOUR_REACHED : Verdict.FREE;
    }

    /** Drops what is older than a day everywhere, and says how much that was and what is left. */
    Swept sweep(int now) {
        int dropped = 0;
        int entries = 0;
        for (var byCampaign : devices.values()) {
            for (var servings : byCampaign.values()) dropped += servings.expire(now);
            byCampaign.values().removeIf(servings -> servings.size() == 0);
            entries += byCampaign.size();
        }
        devices.values().removeIf(Map::isEmpty);
        return new Swept(dropped, devices.size(), entries);
    }
}

/** An index below {@code n}; low ones are more likely. */
static int drawSkewed(Rng rng, int n) {
    double u = rng.nextFloat();
    return (int) (u * u * n);
}

void main(String[] args) {
    var deviceRng = new Rng(31);
    var devices = new ArrayList<String>();
    for (int n = 0; n < DEVICES; n++) devices.add("%08x%08x".formatted(deviceRng.next(), deviceRng.next()));

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var campaigns = new ArrayList<Campaign>();
        for (int id = 0; id < CAMPAIGNS; id++) campaigns.add(new Campaign(rng));
        var caps = new Caps(campaigns);
        var hash = new Hash();
        int now = 0;
        int nextSweep = SWEEP_SECONDS;
        for (int n = 0; n < REQUESTS; n++) {
            now += rng.below(5);
            var device = devices.get(drawSkewed(rng, DEVICES));
            var candidates = new int[2 + rng.below(5)];
            for (int c = 0; c < candidates.length; c++) candidates[c] = drawSkewed(rng, CAMPAIGNS);
            if (now >= nextSweep) {
                var swept = caps.sweep(now);
                hash.add(swept.dropped());
                hash.add(swept.devices());
                hash.add(swept.entries());
                nextSweep += SWEEP_SECONDS;
            }
            hash.add(caps.serve(device, candidates, now));
        }
        for (var campaign : campaigns) {
            hash.add(campaign.served);
            hash.add(campaign.refusedByHour);
            hash.add(campaign.refusedByDay);
        }
        return hash.value();
    });
}
