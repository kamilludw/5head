import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int SIDE = 200;
static final int JUNCTIONS = SIDE * SIDE;
static final int SPACING = 250;
static final int MAIN_EVERY = 20;
static final int MAIN_PACE = 2;

static final int DEPOTS = 3;
static final int DESTINATIONS = 50;
static final int PAIRS = 24;

static final int UNREACHED = Integer.MAX_VALUE;

record Position(int x, int y) {
    double distanceTo(Position other) {
        double dx = x - other.x;
        double dy = y - other.y;
        return Math.sqrt(dx * dx + dy * dy);
    }
}

record Road(int from, int to, int cost) {}

record Route(int cost, int settled, List<Integer> path) {}

record Entry(int priority, int node) {
    boolean isBefore(Entry other) {
        return priority < other.priority || priority == other.priority && node < other.node;
    }
}

/** A binary heap with the lowest entry on top. */
static final class Queue {
    private final List<Entry> items = new ArrayList<>();

    boolean isEmpty() {
        return items.isEmpty();
    }

    void push(Entry item) {
        int i = items.size();
        items.add(item);
        while (i > 0) {
            int parent = (i - 1) / 2;
            if (!item.isBefore(items.get(parent))) break;
            items.set(i, items.get(parent));
            i = parent;
        }
        items.set(i, item);
    }

    Entry pop() {
        var top = items.getFirst();
        var last = items.removeLast();
        if (!items.isEmpty()) siftDown(last);
        return top;
    }

    /** Puts the item in the place of the top and lets it sink. */
    private void siftDown(Entry item) {
        int i = 0;
        while (true) {
            int child = 2 * i + 1;
            if (child >= items.size()) break;
            if (child + 1 < items.size() && items.get(child + 1).isBefore(items.get(child))) child++;
            if (!items.get(child).isBefore(item)) break;
            items.set(i, items.get(child));
            i = child;
        }
        items.set(i, item);
    }
}

/** The cheapest ways from one junction to all others. */
static final class Tree {
    private final int source;
    private final int[] costs = new int[JUNCTIONS];
    private final int[] previous = new int[JUNCTIONS];

    Tree(int source) {
        this.source = source;
        Arrays.fill(costs, UNREACHED);
        costs[source] = 0;
    }

    /** Whether this way to {@code end} is the cheapest so far. */
    boolean improve(int end, int cost, int from) {
        if (cost >= costs[end]) return false;
        costs[end] = cost;
        previous[end] = from;
        return true;
    }

    /** From the source to the target, both included; empty if there is no way. */
    List<Integer> pathTo(int target) {
        if (costs[target] == UNREACHED) return List.of();
        var path = new ArrayList<Integer>();
        path.add(target);
        for (int node = target; node != source; ) {
            node = previous[node];
            path.add(node);
        }
        return path.reversed();
    }
}

/** The roads that leave junction n are those from {@code firstRoad[n]} up to {@code firstRoad[n + 1]}. */
record Network(List<Position> positions, int[] firstRoad, int[] ends, int[] costs) {
    static Network make() {
        var rng = new Rng(1);
        var positions = new ArrayList<Position>(JUNCTIONS);
        for (int node = 0; node < JUNCTIONS; node++) {
            positions.add(new Position(SPACING * (node % SIDE) + rng.below(151), SPACING * (node / SIDE) + rng.below(151)));
        }
        var roads = drawRoads(rng, positions);

        var firstRoad = new int[JUNCTIONS + 1];
        for (var road : roads) firstRoad[road.from + 1]++;
        for (int node = 0; node < JUNCTIONS; node++) firstRoad[node + 1] += firstRoad[node];
        var next = firstRoad.clone();
        var ends = new int[roads.size()];
        var costs = new int[roads.size()];
        for (var road : roads) {
            int slot = next[road.from]++;
            ends[slot] = road.to;
            costs[slot] = road.cost;
        }
        return new Network(positions, firstRoad, ends, costs);
    }

    Tree dijkstra(int source) {
        var tree = new Tree(source);
        var queue = new Queue();
        queue.push(new Entry(0, source));
        while (!queue.isEmpty()) {
            var entry = queue.pop();
            int node = entry.node;
            if (entry.priority > tree.costs[node]) continue;
            for (int road = firstRoad[node]; road < firstRoad[node + 1]; road++) {
                int through = entry.priority + costs[road];
                if (tree.improve(ends[road], through, node)) queue.push(new Entry(through, ends[road]));
            }
        }
        return tree;
    }

    Route aStar(int source, int target) {
        var tree = new Tree(source);
        var isSettled = new boolean[JUNCTIONS];
        int settled = 0;
        var queue = new Queue();
        queue.push(new Entry(bound(source, target), source));
        while (!queue.isEmpty()) {
            int node = queue.pop().node;
            if (isSettled[node]) continue;
            isSettled[node] = true;
            settled++;
            if (node == target) break;
            for (int road = firstRoad[node]; road < firstRoad[node + 1]; road++) {
                int through = tree.costs[node] + costs[road];
                if (tree.improve(ends[road], through, node)) queue.push(new Entry(through + bound(ends[road], target), ends[road]));
            }
        }
        return new Route(tree.costs[target], settled, tree.pathTo(target));
    }

    /** No way between the two costs less. */
    private int bound(int node, int target) {
        return MAIN_PACE * (int) Math.floor(positions.get(node).distanceTo(positions.get(target)));
    }
}

static List<Road> drawRoads(Rng rng, List<Position> positions) {
    var roads = new ArrayList<Road>();
    for (int row = 0; row < SIDE; row++) {
        for (int column = 0; column < SIDE; column++) {
            int node = row * SIDE + column;
            boolean hasRight = column + 1 < SIDE;
            boolean hasLower = row + 1 < SIDE;
            if (hasRight) connect(roads, rng, positions, node, node + 1, 3, row % MAIN_EVERY == 0);
            if (hasLower) connect(roads, rng, positions, node, node + SIDE, 3, column % MAIN_EVERY == 0);
            if (hasRight && hasLower) connect(roads, rng, positions, node, node + SIDE + 1, 17, false);
        }
    }
    return roads;
}

static void connect(List<Road> roads, Rng rng, List<Position> positions, int a, int b, int missing, boolean isMain) {
    int fate = isMain ? missing : rng.below(20);
    if (fate < missing) return;
    int pace = isMain ? MAIN_PACE : 3 + rng.below(4);
    int cost = (int) Math.ceil(positions.get(a).distanceTo(positions.get(b))) * pace;
    if (fate != 19) roads.add(new Road(a, b, cost));
    if (fate != 18) roads.add(new Road(b, a, cost));
}

static void hashPath(Hash hash, List<Integer> path) {
    hash.add(path.size());
    for (int node : path) hash.add(node);
}

void main(String[] args) {
    var network = Network.make();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < DEPOTS; n++) {
            var tree = network.dijkstra(rng.below(JUNCTIONS));
            for (int cost : tree.costs) hash.add(cost);
            for (int m = 0; m < DESTINATIONS; m++) hashPath(hash, tree.pathTo(rng.below(JUNCTIONS)));
        }
        for (int n = 0; n < PAIRS; n++) {
            var route = network.aStar(rng.below(JUNCTIONS), rng.below(JUNCTIONS));
            hash.add(route.cost);
            hash.add(route.settled);
            hashPath(hash, route.path);
        }
        return hash.value();
    });
}
