using FiveHead;

const int Campaigns = 30;

var groups = Group.MakeAll(Pool.Make(1_000, 7));

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    var campaigns = new Campaign[Campaigns];
    for (var c = 0; c < campaigns.Length; c++) campaigns[c] = Campaign.Draw(rng);
    var plan = new Plan(campaigns, groups);
    var (score, kept) = plan.Anneal(rng);
    var moved = plan.Repair();
    foreach (var units in plan.Units) hash.AddInt(units);
    hash.AddFloat(score);
    hash.AddFloat(plan.Score());
    hash.AddInt(kept);
    hash.AddInt(moved);
    hash.AddInt(plan.CountMissing());
    return hash.Value;
});
