import java.util.ArrayList;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int KEYS = 150_000;
static final int LOADS = 90_000;
static final int CHURNS = 150_000;
static final int SCANS = 750;
static final int SCAN_WIDTH = 2000;

static final class Totals implements BTree.Visitor {
    private int count;
    private long sum;

    @Override
    public void visit(int key, int value) {
        count++;
        sum += value;
    }
}

void main(String[] args) {
    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        var tree = new BTree();

        for (int n = 0; n < LOADS; n++) hash.add(tree.insert(rng.below(KEYS), n).orElse(-1));

        int inserts = LOADS;
        for (int n = 0; n < CHURNS; n++) {
            int kind = rng.below(4);
            int key = rng.below(KEYS);
            var value = switch (kind) {
                case 0 -> tree.insert(key, inserts++);
                case 1 -> tree.get(key);
                default -> tree.remove(key);
            };
            hash.add(value.orElse(-1));
        }

        for (int n = 0; n < SCANS; n++) {
            int from = rng.below(KEYS);
            var totals = new Totals();
            tree.scan(from, from + 1 + rng.below(SCAN_WIDTH), totals);
            hash.add(totals.count);
            hash.add((int) totals.sum);
        }

        var keys = new ArrayList<Integer>();
        tree.scan(0, KEYS, (key, _) -> keys.add(key));
        for (int n = 1; n < keys.size(); n += 2) hash.add(tree.remove(keys.get(n)).orElse(-1));

        hash.add(tree.height());
        hash.add(tree.nodeCount());
        tree.scan(0, KEYS, (key, value) -> {
            hash.add(key);
            hash.add(value);
        });
        return hash.value();
    });
}
