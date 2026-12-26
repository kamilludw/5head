using FiveHead;

const int Graphs = 4;
const int Failures = 12;

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < Graphs; n++)
    {
        var graph = JobGraph.Draw(rng);
        var path = graph.CriticalPath();
        hash.AddInt(graph.Ranks[path[0]]);
        foreach (var id in path) hash.AddInt(id);

        var plan = new Plan(graph);
        var firstLength = plan.Length;
        hash.AddInt(firstLength);
        plan.HashPlacements(hash);
        var now = 0;
        for (var failure = 0; failure < Failures; failure++)
        {
            now += 1 + rng.Below(firstLength / Failures);
            var replanned = plan.Fail(rng.Below(Plan.Workers), now);
            hash.AddInt(replanned.Count);
            if (replanned.Count == 0) continue;
            hash.AddInt(replanned[0]);
            hash.AddInt(plan.Length);
        }
        plan.HashPlacements(hash);
    }
    return hash.Value;
});
