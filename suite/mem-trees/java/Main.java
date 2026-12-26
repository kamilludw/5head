import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Rng;

record Batch(int depth, int trees) {}

/** About the same number of nodes for each depth. */
static final List<Batch> BATCHES = List.of(new Batch(4, 16_000), new Batch(8, 1240), new Batch(12, 100), new Batch(16, 8));

record Node(int value, Node left, Node right) {
    static Node grow(Rng rng, int depth) {
        // Arguments are evaluated from left to right, which is the order of the draws.
        return new Node(rng.below(1_000_000), growChild(rng, depth), growChild(rng, depth));
    }

    private static Node growChild(Rng rng, int parentDepth) {
        return parentDepth == 0 || rng.below(16) == 0 ? null : grow(rng, parentDepth - 1);
    }

    static int count(Node node) {
        return node == null ? 0 : 1 + count(node.left) + count(node.right);
    }

    /** Depends on every value and on the shape. */
    static int mix(Node node) {
        return node == null ? 1 : node.value + 31 * mix(node.left) + 17 * mix(node.right);
    }

    /** Goes down at random, for at most as many steps as given. */
    Node descend(Rng rng, int steps) {
        var node = this;
        for (int step = 0; step < steps; step++) {
            var child = rng.below(2) == 0 ? node.left : node.right;
            if (child == null) break;
            node = child;
        }
        return node;
    }
}

void main(String[] args) {
    var large = Node.grow(new Rng(1), 22);

    Bench.run(args, i -> {
        var rng = new Rng(i + 10);
        var hash = new Hash();
        for (var batch : BATCHES) {
            for (int n = 0; n < batch.trees(); n++) {
                var tree = Node.grow(rng, batch.depth());
                hash.add(Node.count(tree));
                hash.add(Node.mix(tree));
            }
        }
        for (int n = 0; n < 20; n++) hash.add(Node.mix(large.descend(rng, 8)));
        return hash.value();
    });
}
