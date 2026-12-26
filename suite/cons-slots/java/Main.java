import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;

static final int INSTANCES = 250;

void main(String[] args) {
    var pool = Pool.make(2_000, 5);

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < INSTANCES; n++) {
            var screen = pool.get(rng.below(pool.size()));
            var solver = new Solver(Loop.draw(rng, screen.blockedCategories()));
            var outcome = solver.solve();
            hash.add(outcome.ordinal());
            hash.add(solver.nodes());
            if (outcome == Solver.Outcome.SOLVED) {
                for (int creative : solver.placed()) hash.add(creative);
            }
        }
        return hash.value();
    });
}
