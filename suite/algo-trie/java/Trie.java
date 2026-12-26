import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

final class Trie {
    /** How many names {@code suggest} gives. */
    static final int LIMIT = 10;

    private final Node root;

    /** @param names at least one */
    Trie(List<Name> names) {
        root = new Node(names.getFirst());
        for (var name : names) insert(name);
    }

    private void insert(Name name) {
        var node = root;
        node.offer(name);
        for (int at = 0; at < name.text().length(); at++) {
            node = node.children.computeIfAbsent(name.text().charAt(at), _ -> new Node(name));
            node.offer(name);
        }
        if (node.name == null || name.isBetterThan(node.name)) node.name = name;
    }

    /** The best names that start with the prefix. */
    List<Name> suggest(String prefix) {
        var names = new ArrayList<Name>();
        var start = root.walk(prefix, 0);
        if (start == null) return names;
        var heap = new CandidateHeap();
        heap.push(new Candidate(start.best, start));
        while (!heap.isEmpty()) {
            var candidate = heap.pop();
            var node = candidate.node;
            if (node == null) {
                names.add(candidate.best);
                if (names.size() == LIMIT) break;
                continue;
            }
            if (node.name != null) heap.push(new Candidate(node.name, null));
            for (var child : node.children.values()) heap.push(new Candidate(child.best, child));
        }
        return names;
    }

    /** The names within one edit of the query, in no particular order. */
    List<Name> lookup(String query) {
        var names = new ArrayList<Name>();
        var node = root;
        for (int at = 0; at < query.length(); at++) {
            char queryLetter = query.charAt(at);
            addEnd(names, node.walk(query, at + 1));
            for (var entry : node.children.entrySet()) {
                var child = entry.getValue();
                addEnd(names, child.walk(query, at));
                if (entry.getKey() != queryLetter) addEnd(names, child.walk(query, at + 1));
            }
            node = node.children.get(queryLetter);
            if (node == null) return names;
        }
        addEnd(names, node);
        for (var child : node.children.values()) addEnd(names, child);
        return names;
    }

    private static void addEnd(List<Name> names, Node end) {
        if (end != null && end.name != null && !names.contains(end.name)) names.add(end.name);
    }

    private static final class Node {
        private final Map<Character, Node> children = new HashMap<>();
        /** The name that ends here, or null. */
        private Name name;
        /** The best name here or below. */
        private Name best;

        Node(Name best) {
            this.best = best;
        }

        void offer(Name name) {
            if (name.isBetterThan(best)) best = name;
        }

        /** Follows the letters from a position on; null if that leads nowhere. */
        Node walk(String letters, int from) {
            var node = this;
            for (int at = from; at < letters.length() && node != null; at++) node = node.children.get(letters.charAt(at));
            return node;
        }
    }

    /** A name, or a node that stands for all names below it; then {@code node} is not null. */
    private record Candidate(Name best, Node node) {}

    /** A binary heap with the best candidate on top. */
    private static final class CandidateHeap {
        private final List<Candidate> items = new ArrayList<>();

        boolean isEmpty() {
            return items.isEmpty();
        }

        void push(Candidate item) {
            int i = items.size();
            items.add(item);
            while (i > 0) {
                int parent = (i - 1) / 2;
                if (items.get(parent).best.isBetterThan(item.best)) break;
                items.set(i, items.get(parent));
                i = parent;
            }
            items.set(i, item);
        }

        Candidate pop() {
            var top = items.getFirst();
            var last = items.removeLast();
            if (!items.isEmpty()) siftDown(last);
            return top;
        }

        /** Puts the item in the place of the top and lets it sink. */
        private void siftDown(Candidate item) {
            int i = 0;
            while (true) {
                int child = 2 * i + 1;
                if (child >= items.size()) break;
                if (child + 1 < items.size() && items.get(child + 1).best.isBetterThan(items.get(child).best)) child++;
                if (item.best.isBetterThan(items.get(child).best)) break;
                items.set(i, items.get(child));
                i = child;
            }
            items.set(i, item);
        }
    }
}
