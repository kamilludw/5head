import java.util.ArrayList;
import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final class Node {
    final int id;
    final int score;
    final List<Node> neighbours = new ArrayList<>();
    /** The number of the last search that reached this node. */
    int seenBy;

    Node(int id, int score) {
        this.id = id;
        this.score = score;
    }

    /** The last neighbour moves into the gap. */
    void removeNeighbour(Node neighbour) {
        int at = neighbours.indexOf(neighbour);
        neighbours.set(at, neighbours.getLast());
        neighbours.removeLast();
    }
}

record Hub(Node node, int total) {
    /** The node whose neighbours have the highest total score. */
    static Hub find(List<Node> nodes) {
        var hub = nodes.getFirst();
        int hubTotal = -1;
        for (var node : nodes) {
            int total = 0;
            for (var neighbour : node.neighbours) total += neighbour.score;
            if (total > hubTotal || total == hubTotal && node.id < hub.id) {
                hub = node;
                hubTotal = total;
            }
        }
        return new Hub(hub, hubTotal);
    }
}

static final class Graph {
    private final Node[] nodes;
    private int links;
    private int nextId;
    private int searches;

    Graph(int size, Rng rng) {
        nodes = new Node[size];
        for (int place = 0; place < size; place++) nodes[place] = createNode(rng);
        for (var node : nodes) linkRandomly(node, 4, rng);
    }

    int links() {
        return links;
    }

    int nextId() {
        return nextId;
    }

    Node randomNode(Rng rng) {
        return nodes[rng.below(nodes.length)];
    }

    void rewire(Rng rng) {
        var node = randomNode(rng);
        if (node.neighbours.isEmpty()) return;
        var old = node.neighbours.get(rng.below(node.neighbours.size()));
        var target = randomNode(rng);
        unlink(node, old);
        link(node, target);
    }

    void replace(Rng rng) {
        int place = rng.below(nodes.length);
        var old = nodes[place];
        for (var neighbour : old.neighbours) neighbour.removeNeighbour(old);
        links -= old.neighbours.size();
        nodes[place] = createNode(rng);
        linkRandomly(nodes[place], 8, rng);
    }

    /** Breadth first; stops at {@code limit} nodes. */
    List<Node> search(Node start, int limit) {
        searches++;
        start.seenBy = searches;
        var found = new ArrayList<Node>();
        found.add(start);
        for (int next = 0; next < found.size(); next++) {
            for (var neighbour : found.get(next).neighbours) {
                if (neighbour.seenBy == searches) continue;
                neighbour.seenBy = searches;
                found.add(neighbour);
                if (found.size() == limit) return found;
            }
        }
        return found;
    }

    Node step(Node from, Rng rng) {
        return from.neighbours.isEmpty() ? randomNode(rng) : from.neighbours.get(rng.below(from.neighbours.size()));
    }

    private Node createNode(Rng rng) {
        return new Node(nextId++, rng.below(1000));
    }

    private void linkRandomly(Node node, int times, Rng rng) {
        for (int n = 0; n < times; n++) link(node, randomNode(rng));
    }

    private void link(Node a, Node b) {
        if (a == b || a.neighbours.contains(b)) return;
        a.neighbours.add(b);
        b.neighbours.add(a);
        links++;
    }

    private void unlink(Node a, Node b) {
        a.removeNeighbour(b);
        b.removeNeighbour(a);
        links--;
    }
}

void main(String[] args) {
    var graph = new Graph(300_000, new Rng(1));

    Bench.run(args, i -> {
        var rng = new Rng(i + 10);
        var hash = new Hash();
        for (int n = 0; n < 40_000; n++) graph.rewire(rng);
        for (int n = 0; n < 4000; n++) graph.replace(rng);
        for (int n = 0; n < 60; n++) {
            var found = graph.search(graph.randomNode(rng), 1500);
            var hub = Hub.find(found);
            hash.add(found.size());
            hash.add(found.getLast().id);
            hash.add(hub.node.id);
            hash.add(hub.total);
        }
        var node = graph.randomNode(rng);
        for (int step = 0; step < 50_000; step++) {
            node = graph.step(node, rng);
            hash.add(node.id);
        }
        hash.add(graph.links());
        hash.add(graph.nextId());
        return hash.value();
    });
}
