using FiveHead;

internal readonly record struct Placement(int Worker, int Start, int End);

/// <param name="Job">Null for the lost run of a job that failed.</param>
internal readonly record struct Slot(int Start, int End, int? Job);

internal sealed class Plan
{
    public const int Workers = 16;
    private const int CoolDown = 5;

    private readonly JobGraph graph;

    /// <summary>Where each job runs.</summary>
    private readonly Placement[] placements;

    /// <summary>The slots of each worker, by time.</summary>
    private readonly List<Slot>[] timelines = new List<Slot>[Workers];

    public Plan(JobGraph graph)
    {
        this.graph = graph;
        placements = new Placement[graph.Jobs.Length];
        for (var worker = 0; worker < Workers; worker++) timelines[worker] = [];
        ScheduleAll();
    }

    public int Length => placements.Max(placement => placement.End);

    private void ScheduleAll()
    {
        var missing = graph.CountDependencies();
        var ready = new PriorityQueue<int, (int, int)>();
        for (var id = 0; id < missing.Length; id++)
        {
            if (missing[id] == 0) ready.Enqueue(id, graph.ByRank(id));
        }
        var free = new PriorityQueue<int, int>(Enumerable.Range(0, Workers).Select(worker => (worker, worker)));
        var running = new PriorityQueue<int, (int End, int Worker)>();
        var now = 0;
        while (true)
        {
            while (ready.Count > 0 && free.TryDequeue(out var worker, out _))
            {
                var id = ready.Dequeue();
                var end = now + graph.Jobs[id].Duration;
                timelines[worker].Add(new Slot(now, end, id));
                placements[id] = new Placement(worker, now, end);
                running.Enqueue(id, (end, worker));
            }
            if (!running.TryPeek(out _, out var next)) return;
            now = next.End;
            while (running.TryPeek(out var id, out var ending) && ending.End == now)
            {
                running.Dequeue();
                free.Enqueue(ending.Worker, ending.Worker);
                foreach (var successor in graph.Jobs[id].Successors)
                {
                    if (--missing[successor] == 0) ready.Enqueue(successor, graph.ByRank(successor));
                }
            }
        }
    }

    /// <summary>Fails what the worker runs now. Returns the jobs that were planned again; the one that failed is the first.</summary>
    public List<int> Fail(int worker, int now)
    {
        var slots = timelines[worker];
        var at = slots.FindIndex(slot => slot.Start <= now && now < slot.End);
        if (at < 0 || slots[at].Job is not { } failed) return [];
        slots[at] = slots[at] with { End = now, Job = null };
        var affected = WithDependants(failed);
        var leaves = affected.ToHashSet();
        foreach (var timeline in timelines) timeline.RemoveAll(slot => slot.Job is { } job && leaves.Contains(job));
        // A job ranks above all that depends on it, so its own dependencies are always placed first.
        foreach (var id in affected.OrderBy(graph.ByRank)) PlaceInGap(id, id == failed ? now + CoolDown : now);
        return affected;
    }

    private List<int> WithDependants(int id)
    {
        List<int> found = [id];
        HashSet<int> seen = [id];
        for (var next = 0; next < found.Count; next++)
        {
            foreach (var successor in graph.Jobs[found[next]].Successors)
            {
                if (seen.Add(successor)) found.Add(successor);
            }
        }
        return found;
    }

    private void PlaceInGap(int id, int notBefore)
    {
        var job = graph.Jobs[id];
        var earliest = notBefore;
        foreach (var dependency in job.Dependencies) earliest = Math.Max(earliest, placements[dependency].End);
        var best = (Start: int.MaxValue, Worker: 0, At: 0);
        for (var worker = 0; worker < Workers; worker++)
        {
            var slots = timelines[worker];
            var start = earliest;
            var at = FirstEndingAfter(slots, earliest);
            for (; at < slots.Count && slots[at].Start < start + job.Duration; at++) start = slots[at].End;
            if (start < best.Start) best = (start, worker, at);
        }
        var end = best.Start + job.Duration;
        timelines[best.Worker].Insert(best.At, new Slot(best.Start, end, id));
        placements[id] = new Placement(best.Worker, best.Start, end);
    }

    private static int FirstEndingAfter(List<Slot> slots, int time)
    {
        var (low, high) = (0, slots.Count);
        while (low < high)
        {
            var middle = (low + high) / 2;
            if (slots[middle].End <= time) low = middle + 1;
            else high = middle;
        }
        return low;
    }

    public void HashPlacements(Hash hash)
    {
        foreach (var placement in placements)
        {
            hash.AddInt(placement.Worker);
            hash.AddInt(placement.Start);
        }
    }
}
