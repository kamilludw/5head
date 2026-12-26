import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.OptionalInt;
import java.util.Set;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int[] DAYPART_STARTS = {0, 6, 10, 16, 20};
static final int CAMPAIGNS = 60;
/** Impressions are allocated in blocks of this many. */
static final int BLOCK = 1000;

static final Comparator<Row> LARGEST_FIRST = Comparator.comparingInt(Row::blocks).reversed()
        .thenComparingInt(row -> row.slot().screen().id())
        .thenComparingInt(row -> row.slot().daypart());
static final Comparator<Allocation> SHORTEST_FIRST = Comparator.comparingInt(Allocation::shortfall).reversed()
        .thenComparingInt(allocation -> allocation.campaign().id());

/** A screen in one daypart, with the blocks a week holds. */
record Slot(Screen screen, int daypart, int capacity) {}

/**
 * @param venuePenalties what a block on each targeted venue costs on top of the screen's own price
 * @param dayparts bit d is set if daypart d is targeted
 */
record Campaign(int id, int goal, Set<String> countries, Map<String, Integer> venuePenalties, int dayparts, int category) {
    static Campaign draw(Rng rng, int id) {
        int goal = 100 + rng.below(900);
        var countries = Pool.COUNTRIES.stream().filter(_ -> rng.below(4) == 0).collect(Collectors.toSet());
        var venuePenalties = new HashMap<String, Integer>();
        for (var venue : Pool.VENUES) {
            int penalty = rng.below(12);
            if (penalty < 8) venuePenalties.put(venue, penalty);
        }
        return new Campaign(id, goal, countries, venuePenalties, 1 + rng.below(31), rng.below(24));
    }

    /** The cost of a block of this slot, or empty if the campaign does not target it. */
    OptionalInt blockCost(Slot slot) {
        var screen = slot.screen();
        if ((dayparts >>> slot.daypart() & 1) == 0 || (screen.blockedCategories() >>> category & 1) == 1) return OptionalInt.empty();
        if (!countries.contains(screen.country())) return OptionalInt.empty();
        Integer penalty = venuePenalties.get(screen.venue());
        return penalty == null ? OptionalInt.empty() : OptionalInt.of(1 + screen.floorCents() / 200 + penalty);
    }
}

record Row(Slot slot, int blocks) {}

record Allocation(Campaign campaign, int delivered, int cost, List<Row> rows) {
    int shortfall() {
        return campaign.goal() - delivered;
    }

    double averageCost() {
        return delivered == 0 ? 0 : (double) cost / delivered;
    }
}

record Plan(FlowNetwork.Flow total, List<Allocation> allocations) {}

record Offer(Slot slot, int cost, FlowNetwork.Edge edge) {}

static List<Slot> makeSlots(List<Screen> pool) {
    var slots = new ArrayList<Slot>();
    for (var screen : pool) {
        var impressions = new int[DAYPART_STARTS.length];
        int[] hourly = screen.hourlyImpressions();
        for (int h = 0; h < hourly.length; h++) impressions[daypartOf(h % 24)] += hourly[h];
        for (int daypart = 0; daypart < impressions.length; daypart++) {
            int capacity = impressions[daypart] / BLOCK;
            if (capacity > 0) slots.add(new Slot(screen, daypart, capacity));
        }
    }
    return slots;
}

static int daypartOf(int hour) {
    int daypart = DAYPART_STARTS.length - 1;
    while (DAYPART_STARTS[daypart] > hour) daypart--;
    return daypart;
}

static Plan allocate(List<Campaign> campaigns, List<Slot> slots, int[] freeBlocks) {
    int source = 0;
    int sink = 1;
    int firstCampaign = 2;
    int firstSlot = firstCampaign + campaigns.size();
    var network = new FlowNetwork(firstSlot + slots.size());
    for (int s = 0; s < freeBlocks.length; s++) network.addEdge(firstSlot + s, sink, freeBlocks[s], 0);
    var offers = new ArrayList<List<Offer>>();
    for (int c = 0; c < campaigns.size(); c++) {
        var campaign = campaigns.get(c);
        network.addEdge(source, firstCampaign + c, campaign.goal(), 0);
        var eligible = new ArrayList<Offer>();
        for (int s = 0; s < slots.size(); s++) {
            var cost = campaign.blockCost(slots.get(s));
            if (cost.isEmpty()) continue;
            var edge = network.addEdge(firstCampaign + c, firstSlot + s, campaign.goal(), cost.getAsInt());
            eligible.add(new Offer(slots.get(s), cost.getAsInt(), edge));
        }
        offers.add(eligible);
    }

    var total = network.minCostMaxFlow(source, sink);

    var allocations = new ArrayList<Allocation>();
    for (int c = 0; c < campaigns.size(); c++) allocations.add(allocationOf(campaigns.get(c), offers.get(c)));
    allocations.sort(SHORTEST_FIRST);
    return new Plan(total, allocations);
}

static Allocation allocationOf(Campaign campaign, List<Offer> offers) {
    int delivered = 0;
    int cost = 0;
    var rows = new ArrayList<Row>();
    for (var offer : offers) {
        int blocks = offer.edge().flow();
        if (blocks == 0) continue;
        delivered += blocks;
        cost += blocks * offer.cost();
        rows.add(new Row(offer.slot(), blocks));
    }
    rows.sort(LARGEST_FIRST);
    return new Allocation(campaign, delivered, cost, rows);
}

void main(String[] args) {
    var slots = makeSlots(Pool.make(600, 4));

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int[] freeBlocks = slots.stream().mapToInt(slot -> slot.capacity() - slot.capacity() * rng.below(60) / 100).toArray();
        var campaigns = IntStream.rangeClosed(1, CAMPAIGNS).mapToObj(id -> Campaign.draw(rng, id)).toList();
        var plan = allocate(campaigns, slots, freeBlocks);

        var hash = new Hash();
        hash.add(plan.total().blocks());
        hash.add(plan.total().cost());
        for (var allocation : plan.allocations()) {
            hash.add(allocation.campaign().id());
            hash.add(allocation.delivered());
            hash.add(allocation.shortfall());
            hash.add((int) allocation.rows().stream().map(row -> row.slot().screen().id()).distinct().count());
            hash.addFloat(allocation.averageCost());
            for (var row : allocation.rows()) {
                hash.add(row.slot().screen().id());
                hash.add(row.slot().daypart());
                hash.add(row.blocks());
            }
        }
        return hash.value();
    });
}
