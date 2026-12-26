import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int REQUESTS_PER_DAY = 60_000;
static final int SECONDS_PER_DAY = 86_400;

/** A screen with what to expect in each hour of the week. */
record Site(Screen screen, int[] hourly) {}

record Request(int second, int hour, Screen screen, int audience) {}

sealed interface Rule {
    boolean matches(Request request);

    static Rule draw(Rng rng) {
        var rules = new ArrayList<Rule>();
        if (rng.below(2) == 0) {
            int from = rng.below(24);
            rules.add(new Hours(from, (from + 6 + rng.below(12)) % 24));
        }
        if (rng.below(3) == 0) rules.add(new AnyOf(Stream.generate(() -> drawTag(rng)).limit(4 + rng.below(8)).toList()));
        if (rng.below(3) == 0) rules.add(new Not(drawTag(rng)));
        if (rng.below(4) == 0) rules.add(new Portrait());
        if (rng.below(3) == 0) rules.add(new MinAudience(rng.below(12)));
        return new AllOf(rules);
    }

    private static Rule drawTag(Rng rng) {
        return new HasTag(Pool.TAGS.get(rng.below(32)));
    }
}

record AllOf(List<Rule> rules) implements Rule {
    public boolean matches(Request request) {
        for (var rule : rules) {
            if (!rule.matches(request)) return false;
        }
        return true;
    }
}

record AnyOf(List<Rule> rules) implements Rule {
    public boolean matches(Request request) {
        for (var rule : rules) {
            if (rule.matches(request)) return true;
        }
        return false;
    }
}

record Not(Rule rule) implements Rule {
    public boolean matches(Request request) {
        return !rule.matches(request);
    }
}

record HasTag(String tag) implements Rule {
    public boolean matches(Request request) {
        return request.screen().tags().contains(tag);
    }
}

/** {@code to} is exclusive; the span may run past midnight. */
record Hours(int from, int to) implements Rule {
    public boolean matches(Request request) {
        int hour = request.hour();
        return from < to ? hour >= from && hour < to : hour >= from || hour < to;
    }
}

record Portrait() implements Rule {
    public boolean matches(Request request) {
        return request.screen().height() > request.screen().width();
    }
}

record MinAudience(int audience) implements Rule {
    public boolean matches(Request request) {
        return request.audience() >= audience;
    }
}

/**
 * @param peakBoost percent added to the bid in peak hours
 * @param capPerScreen plays a day
 * @param weekdays bit d is set if the campaign runs on weekday d
 */
record Campaign(
        int id, int advertiser, int bidCents, int peakBoost, long budget, int capPerScreen, int weekdays,
        List<String> countries, List<String> venues, Rule rule) {

    // Arguments are evaluated from left to right, which is the order of the draws.
    static Campaign draw(Rng rng, int id) {
        return new Campaign(
                id, 1 + rng.below(120), 200 + rng.below(2300), rng.below(50), (20 + rng.below(200)) * 50_000L, 1 + rng.below(6), 1 + rng.below(127),
                Pool.COUNTRIES.stream().filter(_ -> rng.below(4) == 0).toList(), Pool.VENUES.stream().filter(_ -> rng.below(3) == 0).toList(), Rule.draw(rng));
    }

    int category() {
        return advertiser % 24;
    }

    boolean runsOn(int weekday) {
        return (weekdays >> weekday & 1) == 1;
    }

    int bidAt(int hour) {
        return switch (hour) {
            case 7, 8, 16, 17, 18 -> bidCents * (100 + peakBoost) / 100;
            default -> bidCents;
        };
    }
}

enum Verdict { BLOCKED, TARGETING, FLOOR, BUDGET, PACING, FREQUENCY, SEPARATION, ACCEPTED }

record Play(int hour, Screen screen, Campaign campaign, int audience, long cost) {}

/** One campaign's day. */
static final class Flight {
    final Campaign campaign;
    final int[] rejections = new int[Verdict.ACCEPTED.ordinal()];
    int rate = Pacer.FULL_RATE;
    int plays;
    int audience;
    long spent;

    Flight(Campaign campaign) {
        this.campaign = campaign;
    }

    boolean canAfford(long cost) {
        return spent + cost <= campaign.budget();
    }

    void record(Play play) {
        plays++;
        audience += play.audience();
        spent += play.cost();
    }

    void reject(Verdict reason) {
        rejections[reason.ordinal()]++;
    }
}

/** What has played on one screen today. */
static final class ScreenHistory {
    /** How many plays keep a competitor away. */
    static final int SEPARATION = 3;

    private final Map<Integer, Integer> playsByCampaign = new HashMap<>();
    /** Latest first. */
    private final List<Campaign> recent = new ArrayList<>();

    int playsOf(Campaign campaign) {
        return playsByCampaign.getOrDefault(campaign.id(), 0);
    }

    boolean isSeparate(Campaign campaign) {
        for (int ago = 0; ago < recent.size(); ago++) {
            var played = recent.get(ago);
            if (played.category() == campaign.category() && (played.advertiser() != campaign.advertiser() || ago == 0)) return false;
        }
        return true;
    }

    void record(Campaign campaign) {
        playsByCampaign.merge(campaign.id(), 1, Integer::sum);
        if (recent.size() == SEPARATION) recent.removeLast();
        recent.addFirst(campaign);
    }
}

/** Finds the flights that target a country and venue, in the order of their ids. */
static final class TargetingIndex {
    private final Map<String, Map<String, List<Flight>>> byCountry = new HashMap<>();

    TargetingIndex(List<Flight> flights, int weekday) {
        for (var flight : flights) {
            if (!flight.campaign.runsOn(weekday)) continue;
            for (var country : flight.campaign.countries()) {
                var byVenue = byCountry.computeIfAbsent(country, _ -> new HashMap<>());
                for (var venue : flight.campaign.venues()) byVenue.computeIfAbsent(venue, _ -> new ArrayList<>()).add(flight);
            }
        }
    }

    List<Flight> find(Screen screen) {
        return byCountry.getOrDefault(screen.country(), Map.of()).getOrDefault(screen.venue(), List.of());
    }
}

/** Holds back campaigns that spend faster than the day passes. */
static final class Pacer {
    /** A rate is out of this many. */
    static final int FULL_RATE = 1000;
    static final int INTERVAL = 900;

    private final Rng rng;
    private int nextReview = INTERVAL;

    Pacer(int seed) {
        rng = new Rng(seed);
    }

    boolean admits(Flight flight) {
        return rng.below(FULL_RATE) < flight.rate;
    }

    void review(int second, List<Flight> flights) {
        for (; second >= nextReview; nextReview += INTERVAL) {
            for (var flight : flights) {
                boolean isAhead = flight.spent * SECONDS_PER_DAY > flight.campaign.budget() * nextReview;
                flight.rate = isAhead ? Math.max(10, flight.rate * 8 / 10) : Math.min(FULL_RATE, flight.rate * 11 / 10 + 1);
            }
        }
    }
}

record Bid(Flight flight, int cents) {}

record Sale(Flight winner, int priceCents) {}

static final class AdServer {
    final List<Flight> flights;
    private final TargetingIndex index;
    private final Pacer pacer;
    private final List<ScreenHistory> histories;

    AdServer(List<Campaign> campaigns, int screens, int weekday, int seed) {
        flights = campaigns.stream().map(Flight::new).toList();
        index = new TargetingIndex(flights, weekday);
        pacer = new Pacer(seed);
        histories = Stream.generate(ScreenHistory::new).limit(screens).toList();
    }

    /** Sells one slot; null if nobody wants it. Requests must arrive in order of time. */
    Play serve(Request request) {
        var screen = request.screen();
        var history = histories.get(screen.id() - 1);
        pacer.review(request.second(), flights);

        var bids = new ArrayList<Bid>();
        for (var flight : index.find(screen)) {
            int cents = flight.campaign.bidAt(request.hour());
            var verdict = judge(flight, cents, request, history);
            if (verdict == Verdict.ACCEPTED) bids.add(new Bid(flight, cents));
            else flight.reject(verdict);
        }
        if (bids.isEmpty()) return null;

        var sale = runAuction(bids, screen.floorCents());
        var campaign = sale.winner().campaign;
        var play = new Play(request.hour(), screen, campaign, request.audience(), (long) sale.priceCents() * request.audience());
        sale.winner().record(play);
        history.record(campaign);
        return play;
    }

    private Verdict judge(Flight flight, int bidCents, Request request, ScreenHistory history) {
        var campaign = flight.campaign;
        var screen = request.screen();
        if ((screen.blockedCategories() >>> campaign.category() & 1) == 1) return Verdict.BLOCKED;
        if (!campaign.rule().matches(request)) return Verdict.TARGETING;
        if (bidCents < screen.floorCents()) return Verdict.FLOOR;
        if (!flight.canAfford((long) bidCents * request.audience())) return Verdict.BUDGET;
        if (!pacer.admits(flight)) return Verdict.PACING;
        if (history.playsOf(campaign) >= campaign.capPerScreen()) return Verdict.FREQUENCY;
        if (!history.isSeparate(campaign)) return Verdict.SEPARATION;
        return Verdict.ACCEPTED;
    }

    private static Sale runAuction(List<Bid> bids, int floorCents) {
        var best = bids.getFirst();
        int runnerUpCents = 0;
        for (var bid : bids.subList(1, bids.size())) {
            // Bids come in id order, so the lower id keeps a tie.
            if (bid.cents() > best.cents()) {
                runnerUpCents = best.cents();
                best = bid;
            } else {
                runnerUpCents = Math.max(runnerUpCents, bid.cents());
            }
        }
        return new Sale(best.flight(), Math.min(best.cents(), Math.max(floorCents, runnerUpCents + 1)));
    }
}

static final class CountryLine {
    int plays;
    int audience;
    long spent;

    void add(Play play) {
        plays++;
        audience += play.audience();
        spent += play.cost();
    }
}

static final class AdvertiserLine {
    final int advertiser;
    final Set<Integer> screens = new HashSet<>();
    int plays;
    long spent;

    AdvertiserLine(int advertiser) {
        this.advertiser = advertiser;
    }

    void add(Play play) {
        plays++;
        spent += play.cost();
        screens.add(play.screen().id());
    }
}

record Report(
        int closed, int unsold, int[] requestsByHour, int[] playsByHour,
        Map<String, CountryLine> countries, List<AdvertiserLine> advertisers, List<Flight> flights) {

    static Report of(List<Play> log, List<Flight> flights, int[] requestsByHour, int closed) {
        var playsByHour = new int[24];
        var countries = new HashMap<String, CountryLine>();
        var advertisers = new HashMap<Integer, AdvertiserLine>();
        for (var play : log) {
            playsByHour[play.hour()]++;
            countries.computeIfAbsent(play.screen().country(), _ -> new CountryLine()).add(play);
            advertisers.computeIfAbsent(play.campaign().advertiser(), AdvertiserLine::new).add(play);
        }
        return new Report(
                closed, REQUESTS_PER_DAY - closed - log.size(), requestsByHour, playsByHour, new TreeMap<>(countries),
                advertisers.values().stream().sorted(Comparator.comparingLong((AdvertiserLine line) -> -line.spent).thenComparingInt(line -> line.advertiser)).toList(),
                flights.stream().sorted(Comparator.comparingLong((Flight flight) -> -flight.spent).thenComparingInt(flight -> flight.campaign.id())).toList());
    }

    void addTo(Hash hash) {
        hash.add(closed);
        hash.add(unsold);
        for (int hour = 0; hour < 24; hour++) {
            hash.add(requestsByHour[hour]);
            hash.add(playsByHour[hour]);
            hash.addFloat(ratio(playsByHour[hour], requestsByHour[hour]));
        }
        countries.forEach((country, line) -> {
            hash.addString(country);
            hash.add(line.plays);
            hash.add(line.audience);
            hash.add((int) line.spent);
        });
        for (var line : advertisers) {
            hash.add(line.advertiser);
            hash.add(line.plays);
            hash.add((int) line.spent);
            hash.add(line.screens.size());
        }
        for (var flight : flights) {
            hash.add(flight.campaign.id());
            hash.add(flight.plays);
            hash.add(flight.audience);
            hash.add((int) flight.spent);
            hash.addFloat(ratio(flight.spent, flight.campaign.budget()));
            hash.addFloat(ratio(flight.spent, flight.audience));
            for (int count : flight.rejections) hash.add(count);
        }
    }

    private static double ratio(long part, long whole) {
        return whole == 0 ? 0 : (double) part / whole;
    }
}

static Report simulateDay(List<Site> sites, List<Campaign> campaigns, int day) {
    int weekday = day % 7;
    var rng = new Rng(day);
    var server = new AdServer(campaigns, sites.size(), weekday, day + 1000);
    var requestsByHour = new int[24];
    var log = new ArrayList<Play>();
    int closed = 0;
    for (int n = 0; n < REQUESTS_PER_DAY; n++) {
        int second = (int) ((long) n * SECONDS_PER_DAY / REQUESTS_PER_DAY);
        int hour = second / 3600;
        var site = sites.get(rng.below(sites.size()));
        var screen = site.screen();
        if (hour < screen.openHour() || hour >= screen.closeHour()) {
            closed++;
            continue;
        }
        requestsByHour[hour]++;
        int audience = 1 + site.hourly()[weekday * 24 + hour] / 60;
        var play = server.serve(new Request(second, hour, screen, audience));
        if (play != null) log.add(play);
    }
    return Report.of(log, server.flights, requestsByHour, closed);
}

void main(String[] args) {
    var sites = Pool.make(2_000, 5).stream().map(screen -> new Site(screen, screen.hourlyImpressions())).toList();
    var campaignRng = new Rng(5);
    var campaigns = IntStream.rangeClosed(1, 500).mapToObj(id -> Campaign.draw(campaignRng, id)).toList();

    Bench.run(args, i -> {
        var hash = new Hash();
        simulateDay(sites, campaigns, i).addTo(hash);
        return hash.value();
    });
}
