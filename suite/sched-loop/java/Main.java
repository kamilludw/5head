import java.util.ArrayList;
import java.util.List;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int SLOTS_PER_HOUR = 360;
/** Percent of an hour that may be sold; the rest is for house content. */
static final int MAX_SOLD = 95;
/** Limits what a campaign held back by separation rules can catch up on. */
static final int MAX_CREDIT = 300;
/** Slots between two plays of one category. */
static final int CATEGORY_GAP = 4;
static final int HOUSE = 0;
static final int HOUSE_CREATIVES = 8;

static final int ALL_WEEK = 0b111_1111;
static final int WORKING_DAYS = 0b001_1111;
static final int WEEKEND = 0b110_0000;
static final int[] WEEK_PATTERNS = {ALL_WEEK, ALL_WEEK, WORKING_DAYS, WEEKEND};
static final int[] DAYPARTS = {hours(0, 24), hours(6, 10), hours(11, 14), hours(16, 20), hours(7, 10) | hours(16, 19), hours(20, 24)};

/** Bits for the hours from {@code from} until {@code to}. */
static int hours(int from, int to) {
    return ((1 << (to - from)) - 1) << from;
}

static int openHours(Screen screen) {
    return hours(screen.openHour(), screen.closeHour());
}

/**
 * @param weekdays bit 0 is Monday
 * @param hours bit h is the hour from h:00
 * @param share percent of the screen's time in those hours
 * @param gap slots between two of its plays
 */
record Campaign(
        int id, int category, List<String> countries, String avoidedVenue, int firstDay, int flightDays, int weekdays, int hours,
        int share, int spotSlots, int gap, int creatives) {

    // Arguments are evaluated from left to right, which is the order of the draws.
    static Campaign draw(Rng rng, int id) {
        return new Campaign(
                id, rng.below(Pool.CATEGORY_COUNT), IntStream.range(0, 3).mapToObj(_ -> Pool.COUNTRIES.get(rng.below(12))).toList(), Pool.VENUES.get(rng.below(16)),
                rng.below(28), 7 + rng.below(28), WEEK_PATTERNS[rng.below(4)], DAYPARTS[rng.below(6)],
                4 + rng.below(14), 1 + rng.below(3), 2 + rng.below(8), 1 + rng.below(4));
    }

    boolean mayRun(Screen screen, int day) {
        return countries.contains(screen.country()) && !avoidedVenue.equals(screen.venue())
                && (screen.blockedCategories() >>> category & 1) == 0
                && day >= firstDay && day < firstDay + flightDays
                && (weekdays >> (day % 7) & 1) == 1;
    }

    boolean isActive(int hour) {
        return (hours >> hour & 1) == 1;
    }
}

/** A campaign on one screen for one day. */
static final class Booking {
    final Campaign campaign;
    int credit;
    /** First slot at which it may play again. */
    int readyAt;
    int plays;

    Booking(Campaign campaign) {
        this.campaign = campaign;
    }
}

record Play(int slot, int campaign, int creative) {}

static boolean isSoldOut(int[] sold, int active, int share) {
    for (int hour = 0; hour < sold.length; hour++) {
        if ((active >> hour & 1) == 1 && sold[hour] + share > MAX_SOLD) return true;
    }
    return false;
}

static List<Booking> book(List<Campaign> campaigns, Screen screen, int day) {
    var sold = new int[24];
    var bookings = new ArrayList<Booking>();
    for (var campaign : campaigns) {
        int active = campaign.hours() & openHours(screen);
        if (active == 0 || !campaign.mayRun(screen, day) || isSoldOut(sold, active, campaign.share())) continue;
        for (int hour = 0; hour < sold.length; hour++) {
            if ((active >> hour & 1) == 1) sold[hour] += campaign.share();
        }
        bookings.add(new Booking(campaign));
    }
    return bookings;
}

/** The booking with the highest credit that may play now, or null. */
static Booking nextDue(List<Booking> active, int slot, int end, int[] categoryReadyAt) {
    Booking best = null;
    for (var booking : active) {
        if (booking.credit < 0 || best != null && booking.credit <= best.credit) continue;
        var campaign = booking.campaign;
        if (slot + campaign.spotSlots() > end || slot < booking.readyAt || slot < categoryReadyAt[campaign.category()]) continue;
        best = booking;
    }
    return best;
}

static List<Play> buildPlaylist(Screen screen, List<Booking> bookings) {
    var playlist = new ArrayList<Play>();
    var categoryReadyAt = new int[Pool.CATEGORY_COUNT];
    int housePlays = 0;
    for (int h = screen.openHour(); h < screen.closeHour(); h++) {
        int hour = h;
        var active = bookings.stream().filter(booking -> booking.campaign.isActive(hour)).toList();
        int end = (hour + 1) * SLOTS_PER_HOUR;
        int slot = hour * SLOTS_PER_HOUR;
        while (slot < end) {
            var due = nextDue(active, slot, end, categoryReadyAt);
            int length = due == null ? 1 : due.campaign.spotSlots();
            for (var booking : active) booking.credit = Math.min(booking.credit + booking.campaign.share() * length, MAX_CREDIT);
            if (due == null) {
                playlist.add(new Play(slot, HOUSE, housePlays % HOUSE_CREATIVES));
                housePlays++;
            } else {
                var campaign = due.campaign;
                playlist.add(new Play(slot, campaign.id(), due.plays % campaign.creatives()));
                due.plays++;
                due.credit -= 100 * length;
                due.readyAt = slot + length + campaign.gap();
                categoryReadyAt[campaign.category()] = slot + length + CATEGORY_GAP;
            }
            slot += length;
        }
    }
    return playlist;
}

void main(String[] args) {
    var pool = Pool.make(3_000, 2);
    var campaignRng = new Rng(11);
    var campaigns = IntStream.rangeClosed(1, 400).mapToObj(id -> Campaign.draw(campaignRng, id)).toList();

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        int day = 14 + rng.below(14);
        var soldHundredths = new int[campaigns.size() + 1];
        var playedSlots = new int[campaigns.size() + 1];
        for (int n = 0; n < 150; n++) {
            var screen = pool.get(rng.below(pool.size()));
            var bookings = book(campaigns, screen, day);
            for (var play : buildPlaylist(screen, bookings)) {
                hash.add(play.slot());
                hash.add(play.campaign());
                hash.add(play.creative());
            }
            for (var booking : bookings) {
                var campaign = booking.campaign;
                soldHundredths[campaign.id()] += campaign.share() * Integer.bitCount(campaign.hours() & openHours(screen)) * SLOTS_PER_HOUR;
                playedSlots[campaign.id()] += booking.plays * campaign.spotSlots();
            }
        }
        for (var campaign : campaigns) {
            hash.add(soldHundredths[campaign.id()]);
            hash.add(playedSlots[campaign.id()]);
        }
        return hash.value();
    });
}
