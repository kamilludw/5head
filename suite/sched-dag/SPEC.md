# sched-dag

Plan the nightly jobs of a network (render, transcode, push, report) on 16 workers: order them, find the critical path, schedule them, and replan when a job fails.

- One iteration does 4 graphs, one after the other, all drawn from `Rng(i)`. Times are whole minutes from 0.
- **Graph.** 3,000 jobs with ids from 0. Draw, in this order:
  - the duration of each job by id, `1 + below(60)`;
  - a random order of the ids: for `k` from 2,999 down to 1 swap positions `k` and `below(k + 1)`;
  - for each position `k` from 1 on, `below(5)` dependencies: each is the job at position `k - 1 - below(min(k, 200))`; one the job already has is dropped.

  So there are no cycles. A job lists its successors in the order in which these dependencies were added.
- **Topological order.** Kahn's algorithm with a first-in-first-out queue: first the jobs without dependencies by id, then each job as its last dependency is taken.
- **Rank** of a job: the length of the longest path from its start to the end of the graph, its own duration included. The critical path starts at the job with the highest rank and goes on to the successor with the highest rank; the lowest id on a tie.
- **First plan**: list scheduling. Whenever a worker is free and a job is ready, the ready job with the highest rank (then the lowest id) goes to the free worker with the lowest number. Then time moves on to the next end of a job, and all that end at that minute are done before anything starts. Three binary heaps: ready jobs, running jobs by end and worker, free workers.
- **Failures.** 12 per graph. Each moves the clock on by `1 + below(floor(M / 12))`, `M` being the length of the first plan, and draws a worker `below(16)`. The job it runs at that minute (`start <= now < end`) fails; if there is none, nothing happens. The time already spent is lost: that slot ends now and belongs to no job.
- **Replanning.** The failed job and everything that depends on it, directly or not, leave the plan. All other jobs keep their slots. Those that left go back one by one, by rank from the highest, then by id: each takes the earliest gap on any worker that is long enough and starts no earlier than now and the end of its dependencies; the lowest worker on a tie. The failed job itself waits at least 5 minutes from now.
- A worker's slots are a list sorted by time. The search for a gap starts with a binary search for the first slot that ends after the earliest start, and goes on slot by slot.
- Hash, per graph: the highest rank and the critical path; the length of the first plan, and worker and start of each job; per failure the number of jobs replanned and, unless it is 0, the job that failed and the new length of the plan; at the end worker and start of each job again.
