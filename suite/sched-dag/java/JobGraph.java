import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Rng;

/** Jobs by id. */
final class JobGraph {
    private static final int JOB_COUNT = 3_000;
    private static final int LONGEST_JOB = 60;
    private static final int REACH = 200;

    record Job(int duration, List<Integer> dependencies, List<Integer> successors) {}

    private final List<Job> jobs;
    /** For each job, the longest path from its start to the end of the graph. */
    private final int[] ranks;

    private JobGraph(List<Job> jobs) {
        this.jobs = jobs;
        ranks = new int[jobs.size()];
        for (int id : topologicalOrder().reversed()) {
            int longest = 0;
            for (int successor : jobs.get(id).successors()) longest = Math.max(longest, ranks[successor]);
            ranks[id] = jobs.get(id).duration() + longest;
        }
    }

    static JobGraph draw(Rng rng) {
        var jobs = new ArrayList<Job>(JOB_COUNT);
        for (int id = 0; id < JOB_COUNT; id++) jobs.add(new Job(1 + rng.below(LONGEST_JOB), new ArrayList<>(), new ArrayList<>()));
        int[] order = IntStream.range(0, JOB_COUNT).toArray();
        for (int k = JOB_COUNT - 1; k >= 1; k--) {
            int other = rng.below(k + 1);
            int id = order[k];
            order[k] = order[other];
            order[other] = id;
        }
        for (int k = 1; k < JOB_COUNT; k++) {
            int id = order[k];
            var dependencies = jobs.get(id).dependencies();
            for (int left = rng.below(5); left > 0; left--) {
                int dependency = order[k - 1 - rng.below(Math.min(k, REACH))];
                if (dependencies.contains(dependency)) continue;
                dependencies.add(dependency);
                jobs.get(dependency).successors().add(id);
            }
        }
        return new JobGraph(jobs);
    }

    int size() {
        return jobs.size();
    }

    Job job(int id) {
        return jobs.get(id);
    }

    int rank(int id) {
        return ranks[id];
    }

    /** By rank from the highest, then by id. */
    Comparator<Integer> byRank() {
        return (a, b) -> ranks[a] != ranks[b] ? Integer.compare(ranks[b], ranks[a]) : Integer.compare(a, b);
    }

    /** How many dependencies each job has. */
    int[] countDependencies() {
        return jobs.stream().mapToInt(job -> job.dependencies().size()).toArray();
    }

    private List<Integer> topologicalOrder() {
        int[] missing = countDependencies();
        var order = IntStream.range(0, size()).filter(id -> missing[id] == 0).boxed().collect(Collectors.toCollection(ArrayList::new));
        // The queue is the part of the list that this loop has not reached.
        for (int next = 0; next < order.size(); next++) {
            for (int successor : jobs.get(order.get(next)).successors()) {
                if (--missing[successor] == 0) order.add(successor);
            }
        }
        return order;
    }

    List<Integer> criticalPath() {
        var byRank = byRank();
        var path = new ArrayList<Integer>();
        path.add(IntStream.range(0, size()).boxed().min(byRank).orElseThrow());
        while (!jobs.get(path.getLast()).successors().isEmpty()) path.add(Collections.min(jobs.get(path.getLast()).successors(), byRank));
        return path;
    }
}
