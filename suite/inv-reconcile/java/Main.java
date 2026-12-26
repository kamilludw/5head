import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.OptionalInt;
import java.util.TreeMap;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int CREATIVES_PER_CAMPAIGN = 10;

/** How far a play may be from its booking, in seconds. */
static final int TOLERANCE = 90;
static final int LATEST = 1800;

record Booking(int id, String screen, int creative, int at, int priceCents) {
    int campaign() {
        return creative / CREATIVES_PER_CAMPAIGN;
    }
}

record Proof(int id, String screen, int creative, int at, int receivedAt) {}

/** What was booked on one screen, and what it says it played. */
record Day(List<Booking> bookings, List<Proof> proofs) {
    Day() {
        this(new ArrayList<>(), new ArrayList<>());
    }
}

static final class CampaignReport {
    int matched;
    int late;
    int missing;
    int bookedCents;
    int billedCents;
}

static final class ScreenReport {
    final List<Booking> missing = new ArrayList<>();
    final List<Proof> extra = new ArrayList<>();
    int matched;
    int late;
    int billedCents;
    /** Sum over the matched plays. */
    int drift;

    void add(Booking booking, Proof proof, CampaignReport campaign) {
        campaign.bookedCents += booking.priceCents();
        if (proof == null) {
            campaign.missing++;
            missing.add(booking);
            return;
        }
        int delay = proof.at() - booking.at();
        int billed = booking.priceCents();
        if (delay > TOLERANCE) {
            billed /= 2;
            campaign.late++;
            late++;
        } else {
            campaign.matched++;
            matched++;
            drift += delay;
        }
        campaign.billedCents += billed;
        billedCents += billed;
    }

    void addTo(Hash hash) {
        hash.add(matched);
        hash.add(late);
        hash.add(missing.size());
        hash.add(extra.size());
        hash.add(billedCents);
        hash.addFloat(matched == 0 ? 0 : (double) drift / matched);
        for (var booking : missing) hash.add(booking.id());
        for (var proof : extra) hash.add(proof.id());
    }
}

// --- Matching

static Map<String, Day> groupByScreen(List<Booking> bookings, List<Proof> proofs, int asOf) {
    var days = new HashMap<String, Day>();
    for (var booking : bookings) {
        if (booking.at() > asOf) break;
        days.computeIfAbsent(booking.screen(), _ -> new Day()).bookings().add(booking);
    }
    for (var proof : proofs) {
        if (proof.receivedAt() > asOf) break;
        days.computeIfAbsent(proof.screen(), _ -> new Day()).proofs().add(proof);
    }
    var byTime = Comparator.comparingInt(Proof::at).thenComparingInt(Proof::id);
    for (var day : days.values()) day.proofs().sort(byTime);
    return days;
}

/** The proof each booking claims, if any, and which proofs are taken. */
record Claims(Day day, Proof[] proofs, boolean[] taken) {
    static Claims on(Day day) {
        var claims = new Claims(day, new Proof[day.bookings().size()], new boolean[day.proofs().size()]);
        claims.claim(-TOLERANCE, TOLERANCE);
        claims.claim(TOLERANCE + 1, LATEST);
        return claims;
    }

    /** Every booking still without a proof takes the first free one played {@code least} to {@code most} seconds after its time. */
    private void claim(int least, int most) {
        var played = day.proofs();
        int from = 0;
        for (int b = 0; b < proofs.length; b++) {
            var booking = day.bookings().get(b);
            while (from < taken.length && played.get(from).at() < booking.at() + least) from++;
            if (proofs[b] != null) continue;
            for (int p = from; p < taken.length && played.get(p).at() <= booking.at() + most; p++) {
                if (taken[p] || played.get(p).creative() != booking.creative()) continue;
                taken[p] = true;
                proofs[b] = played.get(p);
                break;
            }
        }
    }
}

static ScreenReport reconcile(Day day, Map<Integer, CampaignReport> campaigns) {
    var claims = Claims.on(day);
    var report = new ScreenReport();
    for (int b = 0; b < claims.proofs().length; b++) {
        var booking = day.bookings().get(b);
        report.add(booking, claims.proofs()[b], campaigns.computeIfAbsent(booking.campaign(), _ -> new CampaignReport()));
    }
    for (int p = 0; p < claims.taken().length; p++) {
        if (!claims.taken()[p]) report.extra.add(day.proofs().get(p));
    }
    return report;
}

// --- Setup

record Player(String screen, int clockError, boolean sendsBatches, int[] rotation) {}

/** Draws the bookings of a day and the proofs that the players send. */
static final class Simulation {
    private static final int[] SECONDS = {10, 15, 20, 30};

    final List<Booking> bookings = new ArrayList<>();
    final List<Proof> proofs = new ArrayList<>();
    private final Rng rng = new Rng(77);

    void play(Screen screen) {
        var player = new Player(
                screen.code(), rng.below(10) == 0 ? rng.below(121) - 60 : 0, rng.below(20) == 0, IntStream.range(0, 12).map(_ -> rng.below(2000)).toArray());
        int at = screen.openHour() * 3600 + rng.below(30);
        while (at < screen.closeHour() * 3600) {
            int creative = pick(player);
            int seconds = SECONDS[rng.below(4)];
            bookings.add(new Booking(bookings.size() + 1, screen.code(), creative, at, 20 + rng.below(180)));
            var playedAt = drawPlay(at);
            if (playedAt.isPresent()) {
                prove(player, creative, playedAt.getAsInt());
                if (rng.below(100) == 0) prove(player, creative, playedAt.getAsInt());
            }
            if (rng.below(60) == 0) prove(player, pick(player), at + rng.below(60));
            at += seconds + rng.below(60);
        }
    }

    private int pick(Player player) {
        return player.rotation()[rng.below(player.rotation().length)];
    }

    /** When a booking really plays, if it does. */
    private OptionalInt drawPlay(int at) {
        int fate = rng.below(100);
        if (fate < 4) return OptionalInt.empty();
        return OptionalInt.of(fate < 9 ? at + 91 + rng.below(2700) : at + rng.below(61) - 20);
    }

    private void prove(Player player, int creative, int playedAt) {
        int receivedAt = playedAt + rng.below(player.sendsBatches() ? 14_400 : 120);
        proofs.add(new Proof(proofs.size() + 1, player.screen(), creative, playedAt + player.clockError(), receivedAt));
    }
}

void main(String[] args) {
    var simulation = new Simulation();
    for (var screen : Pool.make(250, 12)) simulation.play(screen);
    var bookings = simulation.bookings.stream().sorted(Comparator.comparingInt(Booking::at).thenComparingInt(Booking::id)).toList();
    var proofs = simulation.proofs.stream().sorted(Comparator.comparingInt(Proof::receivedAt).thenComparingInt(Proof::id)).toList();

    Bench.run(args, i -> {
        int asOf = 36_000 + new Rng(i).below(57_600);
        var campaigns = new HashMap<Integer, CampaignReport>();
        var hash = new Hash();
        new TreeMap<>(groupByScreen(bookings, proofs, asOf)).forEach((code, day) -> {
            hash.addString(code);
            reconcile(day, campaigns).addTo(hash);
        });
        new TreeMap<>(campaigns).forEach((id, campaign) -> {
            hash.add(id);
            hash.add(campaign.matched);
            hash.add(campaign.late);
            hash.add(campaign.missing);
            hash.add(campaign.bookedCents);
            hash.add(campaign.billedCents);
        });
        return hash.value();
    });
}
