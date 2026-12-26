import java.util.ArrayList;
import java.util.List;
import java.util.OptionalInt;

final class BTree {
    private static final int DEGREE = 16;
    private static final int MIN_KEYS = DEGREE - 1;
    private static final int MAX_KEYS = 2 * DEGREE - 1;

    interface Visitor {
        void visit(int key, int value);
    }

    private Node root = new Node(new IntList(), new IntList(), new ArrayList<>());

    int height() {
        return root.height();
    }

    int nodeCount() {
        return root.countNodes();
    }

    OptionalInt get(int key) {
        return root.get(key);
    }

    /** Returns the value replaced. */
    OptionalInt insert(int key, int value) {
        var replaced = root.insert(key, value);
        if (root.keys.size() > MAX_KEYS) {
            root = new Node(new IntList(), new IntList(), new ArrayList<>(List.of(root)));
            root.splitIfOverfull(0);
        }
        return replaced;
    }

    /** Returns the value removed. */
    OptionalInt remove(int key) {
        var removed = root.remove(key);
        if (root.keys.size() == 0 && !root.isLeaf()) root = root.children.getFirst();
        return removed;
    }

    /** Visits the entries with {@code from <= key < to} in ascending order. */
    void scan(int from, int to, Visitor visitor) {
        root.scan(from, to, visitor);
    }

    private record Entry(int key, int value) {}

    /** {@code children[k]} holds what lies between {@code keys[k - 1]} and {@code keys[k]}; a leaf has none. */
    private record Node(IntList keys, IntList values, List<Node> children) {
        boolean isLeaf() {
            return children.isEmpty();
        }

        int height() {
            return isLeaf() ? 1 : 1 + children.getFirst().height();
        }

        int countNodes() {
            return 1 + children.stream().mapToInt(Node::countNodes).sum();
        }

        OptionalInt get(int key) {
            int at = keys.binarySearch(key);
            if (at >= 0) return OptionalInt.of(values.get(at));
            return isLeaf() ? OptionalInt.empty() : children.get(~at).get(key);
        }

        /** Returns the value replaced. May leave this node with one key too many. */
        OptionalInt insert(int key, int value) {
            int at = keys.binarySearch(key);
            if (at >= 0) return OptionalInt.of(values.set(at, value));
            if (isLeaf()) {
                keys.insert(~at, key);
                values.insert(~at, value);
                return OptionalInt.empty();
            }
            var replaced = children.get(~at).insert(key, value);
            splitIfOverfull(~at);
            return replaced;
        }

        void splitIfOverfull(int at) {
            var child = children.get(at);
            if (child.keys.size() <= MAX_KEYS) return;
            var right = new Node(child.keys.splitOff(DEGREE + 1), child.values.splitOff(DEGREE + 1), new ArrayList<>());
            if (!child.isLeaf()) {
                var moved = child.children.subList(DEGREE + 1, child.children.size());
                right.children.addAll(moved);
                moved.clear();
            }
            keys.insert(at, child.keys.removeLast());
            values.insert(at, child.values.removeLast());
            children.add(at + 1, right);
        }

        /** Returns the value removed. May leave this node with one key too few. */
        OptionalInt remove(int key) {
            int found = keys.binarySearch(key);
            if (isLeaf()) {
                if (found < 0) return OptionalInt.empty();
                keys.remove(found);
                return OptionalInt.of(values.remove(found));
            }
            if (found < 0) {
                var removed = children.get(~found).remove(key);
                topUp(~found);
                return removed;
            }
            var last = children.get(found).removeLast();
            keys.set(found, last.key);
            int removed = values.set(found, last.value);
            topUp(found);
            return OptionalInt.of(removed);
        }

        void scan(int from, int to, Visitor visitor) {
            int found = keys.binarySearch(from);
            for (int at = found >= 0 ? found : ~found; ; at++) {
                if (!isLeaf()) children.get(at).scan(from, to, visitor);
                if (at == keys.size() || keys.get(at) >= to) return;
                visitor.visit(keys.get(at), values.get(at));
            }
        }

        private Entry removeLast() {
            if (isLeaf()) return new Entry(keys.removeLast(), values.removeLast());
            var last = children.getLast().removeLast();
            topUp(children.size() - 1);
            return last;
        }

        /** Gives a child with too few keys one from a sibling, or merges the two. */
        private void topUp(int at) {
            if (children.get(at).keys.size() >= MIN_KEYS) return;
            if (at > 0 && children.get(at - 1).keys.size() > MIN_KEYS) moveRight(at - 1);
            else if (at < keys.size() && children.get(at + 1).keys.size() > MIN_KEYS) moveLeft(at);
            else mergeAround(Math.max(at - 1, 0));
        }

        /** The last entry of the child left of the key goes up, and the key down to the right. */
        private void moveRight(int at) {
            var left = children.get(at);
            var right = children.get(at + 1);
            right.keys.insert(0, keys.set(at, left.keys.removeLast()));
            right.values.insert(0, values.set(at, left.values.removeLast()));
            if (!left.isLeaf()) right.children.addFirst(left.children.removeLast());
        }

        /** The first entry of the child right of the key goes up, and the key down to the left. */
        private void moveLeft(int at) {
            var left = children.get(at);
            var right = children.get(at + 1);
            left.keys.add(keys.set(at, right.keys.remove(0)));
            left.values.add(values.set(at, right.values.remove(0)));
            if (!right.isLeaf()) left.children.add(right.children.removeFirst());
        }

        private void mergeAround(int at) {
            var left = children.get(at);
            var right = children.remove(at + 1);
            left.keys.add(keys.remove(at));
            left.keys.addAll(right.keys);
            left.values.add(values.remove(at));
            left.values.addAll(right.values);
            left.children.addAll(right.children);
        }
    }
}
