import java.util.Arrays;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static void hashSolution(Hash hash, Formula formula) {
    var solver = new Solver(formula);
    var outcome = solver.solve();
    hash.add(outcome.ordinal());
    hash.add(solver.decisions);
    hash.add(solver.propagated);
    hash.add(solver.conflicts);
    if (outcome != Solver.Outcome.HOLDS) return;
    long satisfied = Arrays.stream(formula.clauses()).filter(clause -> Arrays.stream(clause).anyMatch(solver::isSet)).count();
    hash.add((int) satisfied);
    for (int v = 0; v < formula.variables(); v++) hash.add(solver.isSet(Formula.isTrue(v)) ? 1 : 0);
}

void main(String[] args) {
    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < 8; n++) hashSolution(hash, Formula.drawRandom(rng));
        for (int n = 0; n < 10; n++) hashSolution(hash, Formula.drawColouring(rng));
        hashSolution(hash, Formula.drawPigeonhole(rng));
        return hash.value();
    });
}
