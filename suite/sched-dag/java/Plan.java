import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.PriorityQueue;
import java.util.Set;
import lib.Hash;

final class Plan {
    static final int WORKERS = 16;
    private static final int COOL_DOWN = 5;
    /** In a slot: the lost run of a job that failed. */
    private static final int LOST = -1;

    private record Placement(int worker, int start, int end) {}

    private record Slot(int start, int end, int job) {}

    private record Run(int end, int worker, int job) {}

    private record Gap(int start, int worker, int at) {}

    private final JobGraph graph;
    /** Where each job runs. */
    private final Placement[] placements;
    /** The slots of each worker, by time. */
    private final List<List<Slot>> timelines = new ArrayList<>(WORKERS);

    Plan(JobGraph graph) {
        this.graph = graph;
        placements = new Placement[graph.size()];
        for (int worker = 0; worker < WORKERS; worker++) timelines.add(new ArrayList<>());
        scheduleAll();
    }

    int length() {
        int length = 0;
        for (var placement : placements) length = Math.max(length, placement.end());
        return length;
    }

    private void scheduleAll() {
        int[] missing = graph.countDependencies();
        var ready = new PriorityQueue<>(graph.byRank());
        for (int id = 0; id < missing.length; id++) {
            if (missing[id] == 0) ready.add(id);
        }
        var free = new PriorityQueue<Integer>();
        for (int worker = 0; worker < WORKERS; worker++) free.add(worker);
        var running = new PriorityQueue<>(Comparator.comparingInt(Run::end).thenComparingInt(Run::worker));
        int now = 0;
        while (true) {
            while (!ready.isEmpty() && !free.isEmpty()) {
                int worker = free.remove();
                int id = ready.remove();
                int end = now + graph.job(id).duration();
                timelines.get(worker).add(new Slot(now, end, id));
                placements[id] = new Placement(worker, now, end);
                running.add(new Run(end, worker, id));
            }
            if (running.isEmpty()) return;
            now = running.element().end();
            while (!running.isEmpty() && running.element().end() == now) {
                var done = running.remove();
                free.add(done.worker());
                for (int successor : graph.job(done.job()).successors()) {
                    if (--missing[successor] == 0) ready.add(successor);
                }
            }
        }
    }

    /** Fails what the worker runs now. Returns the jobs that were planned again; the one that failed is the first. */
    List<Integer> fail(int worker, int now) {
        var slots = timelines.get(worker);
        int at = 0;
        while (at < slots.size() && (slots.get(at).start() > now || now >= slots.get(at).end())) at++;
        if (at == slots.size() || slots.get(at).job() == LOST) return List.of();
        int failed = slots.get(at).job();
        slots.set(at, new Slot(slots.get(at).start(), now, LOST));
        var affected = withDependants(failed);
        var leaves = new HashSet<>(affected);
        for (var timeline : timelines) timeline.removeIf(slot -> leaves.contains(slot.job()));
        // A job ranks above all that depends on it, so its own dependencies are always placed first.
        for (int id : affected.stream().sorted(graph.byRank()).toList()) placeInGap(id, id == failed ? now + COOL_DOWN : now);
        return affected;
    }

    private List<Integer> withDependants(int id) {
        var found = new ArrayList<>(List.of(id));
        var seen = new HashSet<>(Set.of(id));
        for (int next = 0; next < found.size(); next++) {
            for (int successor : graph.job(found.get(next)).successors()) {
                if (seen.add(successor)) found.add(successor);
            }
        }
        return found;
    }

    private void placeInGap(int id, int notBefore) {
        var job = graph.job(id);
        int earliest = notBefore;
        for (int dependency : job.dependencies()) earliest = Math.max(earliest, placements[dependency].end());
        var best = new Gap(Integer.MAX_VALUE, 0, 0);
        for (int worker = 0; worker < WORKERS; worker++) {
            var slots = timelines.get(worker);
            int start = earliest;
            int at = firstEndingAfter(slots, earliest);
            for (; at < slots.size() && slots.get(at).start() < start + job.duration(); at++) start = slots.get(at).end();
            if (start < best.start()) best = new Gap(start, worker, at);
        }
        int end = best.start() + job.duration();
        timelines.get(best.worker()).add(best.at(), new Slot(best.start(), end, id));
        placements[id] = new Placement(best.worker(), best.start(), end);
    }

    private static int firstEndingAfter(List<Slot> slots, int time) {
        int low = 0;
        int high = slots.size();
        while (low < high) {
            int middle = (low + high) / 2;
            if (slots.get(middle).end() <= time) low = middle + 1;
            else high = middle;
        }
        return low;
    }

    void addPlacementsTo(Hash hash) {
        for (var placement : placements) {
            hash.add(placement.worker());
            hash.add(placement.start());
        }
    }
}
