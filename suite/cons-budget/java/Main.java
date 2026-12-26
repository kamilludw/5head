import java.util.ArrayList;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;

static final int CAMPAIGNS = 30;

void main(String[] args) {
    var groups = Group.makeAll(Pool.make(1_000, 7));

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        var campaigns = new ArrayList<Campaign>();
        for (int c = 0; c < CAMPAIGNS; c++) campaigns.add(Campaign.draw(rng));
        var plan = new Plan(campaigns, groups);
        var annealed = plan.anneal(rng);
        int moved = plan.repair();
        plan.addUnitsTo(hash);
        hash.addFloat(annealed.score());
        hash.addFloat(plan.score());
        hash.add(annealed.kept());
        hash.add(moved);
        hash.add(plan.countMissing());
        return hash.value();
    });
}
