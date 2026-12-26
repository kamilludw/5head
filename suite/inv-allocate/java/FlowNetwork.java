import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

final class FlowNetwork {
    private static final int UNREACHED = -1;

    private final List<List<Edge>> adjacency = new ArrayList<>();
    private final int[] potentials;
    private int[] levels;
    /** Per node, the first edge that the current blocking flow has not used up. */
    private int[] nextEdge;

    record Flow(int blocks, int cost) {}

    /** One direction of a pair: what flows through an edge is what its reverse has left. */
    static final class Edge {
        private final int to;
        private final int cost;
        private int residual;
        private Edge reverse;

        private Edge(int to, int capacity, int cost) {
            this.to = to;
            this.cost = cost;
            residual = capacity;
        }

        int flow() {
            return reverse.residual;
        }
    }

    FlowNetwork(int nodes) {
        for (int node = 0; node < nodes; node++) adjacency.add(new ArrayList<>());
        potentials = new int[nodes];
    }

    Edge addEdge(int from, int to, int capacity, int cost) {
        var edge = new Edge(to, capacity, cost);
        edge.reverse = new Edge(from, 0, -cost);
        edge.reverse.reverse = edge;
        adjacency.get(from).add(edge);
        adjacency.get(to).add(edge.reverse);
        return edge;
    }

    /** Sends as much as possible from source to sink, at the lowest cost for that amount. Costs must not be negative. */
    Flow minCostMaxFlow(int source, int sink) {
        int blocks = 0;
        int cost = 0;
        while (raisePotentials(source, sink)) {
            int pushed = 0;
            while (assignLevels(source, sink)) {
                nextEdge = new int[potentials.length];
                pushed += push(source, sink, Integer.MAX_VALUE);
            }
            blocks += pushed;
            cost += pushed * (potentials[sink] - potentials[source]);
        }
        return new Flow(blocks, cost);
    }

    private int reducedCost(int from, Edge edge) {
        return edge.cost + potentials[from] - potentials[edge.to];
    }

    /** Makes the shortest paths to the sink free under reduced costs. False if the sink is out of reach. */
    private boolean raisePotentials(int source, int sink) {
        var distances = new int[potentials.length];
        Arrays.fill(distances, Integer.MAX_VALUE);
        distances[source] = 0;
        var buckets = new ArrayList<List<Integer>>();
        buckets.add(new ArrayList<>(List.of(source)));
        for (int distance = 0; distance < buckets.size() && distance < distances[sink]; distance++) {
            var bucket = buckets.get(distance);
            // The bucket grows during the loop when an edge is free.
            for (int i = 0; i < bucket.size(); i++) {
                int node = bucket.get(i);
                if (distances[node] != distance) continue;
                for (var edge : adjacency.get(node)) {
                    if (edge.residual == 0) continue;
                    int next = distance + reducedCost(node, edge);
                    if (next >= distances[edge.to]) continue;
                    distances[edge.to] = next;
                    while (buckets.size() <= next) buckets.add(new ArrayList<>());
                    buckets.get(next).add(edge.to);
                }
            }
        }
        int limit = distances[sink];
        if (limit == Integer.MAX_VALUE) return false;
        for (int node = 0; node < potentials.length; node++) potentials[node] += Math.min(distances[node], limit);
        return true;
    }

    /** Numbers the nodes by steps from the source over free edges. False if none lead to the sink. */
    private boolean assignLevels(int source, int sink) {
        levels = new int[potentials.length];
        Arrays.fill(levels, UNREACHED);
        levels[source] = 0;
        var queue = new int[potentials.length];
        queue[0] = source;
        int queued = 1;
        for (int i = 0; i < queued; i++) {
            int node = queue[i];
            for (var edge : adjacency.get(node)) {
                if (edge.residual == 0 || levels[edge.to] != UNREACHED || reducedCost(node, edge) != 0) continue;
                levels[edge.to] = levels[node] + 1;
                queue[queued++] = edge.to;
            }
        }
        return levels[sink] != UNREACHED;
    }

    /** Sends up to {@code limit} from the node to the sink along free edges, one level at a time. */
    private int push(int node, int sink, int limit) {
        if (node == sink) return limit;
        var edges = adjacency.get(node);
        int pushed = 0;
        for (; nextEdge[node] < edges.size(); nextEdge[node]++) {
            var edge = edges.get(nextEdge[node]);
            if (edge.residual == 0 || levels[edge.to] != levels[node] + 1 || reducedCost(node, edge) != 0) continue;
            int amount = push(edge.to, sink, Math.min(limit - pushed, edge.residual));
            edge.residual -= amount;
            edge.reverse.residual += amount;
            pushed += amount;
            if (pushed == limit) break;
        }
        return pushed;
    }
}
