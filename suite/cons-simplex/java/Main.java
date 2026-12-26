import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int PROGRAMMES = 36;

void main(String[] args) {
    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < PROGRAMMES; n++) hashResult(hash, Programme.draw(rng));
        return hash.value();
    });
}

static void hashResult(Hash hash, Programme programme) {
    var tableau = new Tableau(programme);
    var outcome = tableau.solve();
    hash.add(outcome.ordinal());
    hash.add(tableau.pivots());
    if (outcome == Tableau.Outcome.INFEASIBLE) addRounded(hash, tableau.gain(0));
    if (outcome != Tableau.Outcome.OPTIMAL) return;
    addRounded(hash, -tableau.gain(0));
    for (double value : tableau.solution()) addRounded(hash, value);
    // The rows of the screens come first, so their slacks do too.
    int firstSlack = 1 + programme.objective().length;
    for (int s = 0; s < Programme.SCREENS; s++) addRounded(hash, -tableau.gain(firstSlack + s));
}

static void addRounded(Hash hash, double x) {
    hash.add((int) (long) Math.floor(x * 1e6 + 0.5));
}
