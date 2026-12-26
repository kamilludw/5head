using FiveHead;

internal sealed record Job(int Duration)
{
    public List<int> Dependencies { get; } = [];
    public List<int> Successors { get; } = [];
}

/// <summary>Jobs by id.</summary>
internal sealed class JobGraph
{
    private const int JobCount = 3_000;
    private const int LongestJob = 60;
    private const int Reach = 200;

    public Job[] Jobs { get; }

    /// <summary>For each job, the longest path from its start to the end of the graph.</summary>
    public int[] Ranks { get; }

    private JobGraph(Job[] jobs)
    {
        Jobs = jobs;
        Ranks = new int[jobs.Length];
        foreach (var id in TopologicalOrder().AsEnumerable().Reverse())
        {
            var longest = 0;
            foreach (var successor in jobs[id].Successors) longest = Math.Max(longest, Ranks[successor]);
            Ranks[id] = jobs[id].Duration + longest;
        }
    }

    public static JobGraph Draw(Rng rng)
    {
        var jobs = new Job[JobCount];
        for (var id = 0; id < jobs.Length; id++) jobs[id] = new Job(1 + rng.Below(LongestJob));
        var order = Enumerable.Range(0, jobs.Length).ToArray();
        for (var k = order.Length - 1; k >= 1; k--)
        {
            var other = rng.Below(k + 1);
            (order[k], order[other]) = (order[other], order[k]);
        }
        for (var k = 1; k < order.Length; k++)
        {
            var id = order[k];
            for (var left = rng.Below(5); left > 0; left--)
            {
                var dependency = order[k - 1 - rng.Below(Math.Min(k, Reach))];
                if (jobs[id].Dependencies.Contains(dependency)) continue;
                jobs[id].Dependencies.Add(dependency);
                jobs[dependency].Successors.Add(id);
            }
        }
        return new JobGraph(jobs);
    }

    /// <summary>How many dependencies each job has.</summary>
    public int[] CountDependencies() => Array.ConvertAll(Jobs, job => job.Dependencies.Count);

    private List<int> TopologicalOrder()
    {
        var missing = CountDependencies();
        var order = Enumerable.Range(0, Jobs.Length).Where(id => missing[id] == 0).ToList();
        // The queue is the part of the list that this loop has not reached.
        for (var next = 0; next < order.Count; next++)
        {
            foreach (var successor in Jobs[order[next]].Successors)
            {
                if (--missing[successor] == 0) order.Add(successor);
            }
        }
        return order;
    }

    /// <summary>What sorts jobs by rank from the highest, then by id.</summary>
    public (int, int) ByRank(int id) => (-Ranks[id], id);

    public List<int> CriticalPath()
    {
        List<int> path = [Enumerable.Range(0, Jobs.Length).MinBy(ByRank)];
        while (Jobs[path[^1]].Successors is { Count: > 0 } successors) path.Add(successors.MinBy(ByRank));
        return path;
    }
}
