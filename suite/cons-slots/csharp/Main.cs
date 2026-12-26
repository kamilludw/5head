using FiveHead;

const int Instances = 250;

var pool = Pool.Make(2_000, 5);

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < Instances; n++)
    {
        var screen = pool[rng.Below(pool.Length)];
        var solver = new Solver(Loop.Draw(rng, screen.BlockedCategories));
        var outcome = solver.Solve();
        hash.AddInt((int)outcome);
        hash.AddInt(solver.Nodes);
        if (outcome != Outcome.Solved) continue;
        foreach (var creative in solver.Placed) hash.AddInt(creative!.Value);
    }
    return hash.Value;
});
