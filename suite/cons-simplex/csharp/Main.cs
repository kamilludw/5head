using FiveHead;

const int Programmes = 36;

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < Programmes; n++) HashResult(hash, Programme.Draw(rng));
    return hash.Value;
});

static void HashResult(Hash hash, Programme programme)
{
    var tableau = new Tableau(programme);
    var outcome = tableau.Solve();
    hash.AddInt((int)outcome);
    hash.AddInt(tableau.Pivots);
    if (outcome == Outcome.Infeasible) AddRounded(hash, tableau.Gains[0]);
    if (outcome != Outcome.Optimal) return;
    AddRounded(hash, -tableau.Gains[0]);
    foreach (var value in tableau.Solution()) AddRounded(hash, value);
    // The rows of the screens come first, so their slacks do too.
    foreach (var gain in tableau.Gains.AsSpan(1 + programme.Objective.Length, Programme.Screens)) AddRounded(hash, -gain);
}

static void AddRounded(Hash hash, double x) => hash.AddInt((long)Math.Floor(x * 1e6 + 0.5));
