import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int GRAPHS = 4;
static final int FAILURES = 12;

void main(String[] args) {
    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < GRAPHS; n++) {
            var graph = JobGraph.draw(rng);
            var path = graph.criticalPath();
            hash.add(graph.rank(path.getFirst()));
            path.forEach(hash::add);

            var plan = new Plan(graph);
            int firstLength = plan.length();
            hash.add(firstLength);
            plan.addPlacementsTo(hash);
            int now = 0;
            for (int failure = 0; failure < FAILURES; failure++) {
                now += 1 + rng.below(firstLength / FAILURES);
                var replanned = plan.fail(rng.below(Plan.WORKERS), now);
                hash.add(replanned.size());
                if (replanned.isEmpty()) continue;
                hash.add(replanned.getFirst());
                hash.add(plan.length());
            }
            plan.addPlacementsTo(hash);
        }
        return hash.value();
    });
}
