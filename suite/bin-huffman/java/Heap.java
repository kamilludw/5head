import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** A binary heap; the least weight comes first, then the least order. */
final class Heap {
    private final List<Node> nodes = new ArrayList<>();

    int size() {
        return nodes.size();
    }

    void push(Node node) {
        nodes.add(node);
        int at = nodes.size() - 1;
        while (at > 0) {
            int parent = (at - 1) / 2;
            if (!nodes.get(at).isBefore(nodes.get(parent))) return;
            Collections.swap(nodes, at, parent);
            at = parent;
        }
    }

    /** For a heap that is not empty. */
    Node pop() {
        int last = nodes.size() - 1;
        Collections.swap(nodes, 0, last);
        var least = nodes.removeLast();
        int at = 0;
        while (true) {
            int child = 2 * at + 1;
            if (child >= last) return least;
            if (child + 1 < last && nodes.get(child + 1).isBefore(nodes.get(child))) child++;
            if (!nodes.get(child).isBefore(nodes.get(at))) return least;
            Collections.swap(nodes, at, child);
            at = child;
        }
    }
}
