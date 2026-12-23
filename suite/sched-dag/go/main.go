package main

import (
	"cmp"
	"container/heap"
	"slices"
	"sort"

	lib "fivehead/lib/go"
)

const (
	graphs     = 4
	jobCount   = 3_000
	workers    = 16
	failures   = 12
	longestJob = 60
	reach      = 200
	coolDown   = 5
	// lost marks the slot of a job that failed.
	lost = -1
)

type job struct {
	id, duration             int
	dependencies, successors []int
}

func drawJobs(rng *lib.Rng) []job {
	jobs := make([]job, jobCount)
	order := make([]int, jobCount)
	for id := range jobs {
		jobs[id] = job{id: id, duration: 1 + rng.Below(longestJob)}
		order[id] = id
	}
	for k := jobCount - 1; k > 0; k-- {
		other := rng.Below(k + 1)
		order[k], order[other] = order[other], order[k]
	}
	for k := 1; k < jobCount; k++ {
		j := &jobs[order[k]]
		for range rng.Below(5) {
			dependency := order[k-1-rng.Below(min(k, reach))]
			if slices.Contains(j.dependencies, dependency) {
				continue
			}
			j.dependencies = append(j.dependencies, dependency)
			jobs[dependency].successors = append(jobs[dependency].successors, j.id)
		}
	}
	return jobs
}

// countDependencies returns how many jobs each job waits for.
func countDependencies(jobs []job) []int {
	missing := make([]int, len(jobs))
	for id := range jobs {
		missing[id] = len(jobs[id].dependencies)
	}
	return missing
}

func topologicalOrder(jobs []job) []int {
	missing := countDependencies(jobs)
	order := make([]int, 0, len(jobs))
	for id := range jobs {
		if missing[id] == 0 {
			order = append(order, id)
		}
	}
	// The queue is the part of order that this loop has not reached.
	for next := 0; next < len(order); next++ {
		for _, successor := range jobs[order[next]].successors {
			missing[successor]--
			if missing[successor] == 0 {
				order = append(order, successor)
			}
		}
	}
	return order
}

// rankJobs returns for each job the longest path from its start to the end of the graph.
func rankJobs(jobs []job) []int {
	ranks := make([]int, len(jobs))
	for _, id := range slices.Backward(topologicalOrder(jobs)) {
		longest := 0
		for _, successor := range jobs[id].successors {
			longest = max(longest, ranks[successor])
		}
		ranks[id] = jobs[id].duration + longest
	}
	return ranks
}

func criticalPath(jobs []job, ranks []int) []int {
	byRank := func(a, b int) int { return cmp.Or(cmp.Compare(ranks[b], ranks[a]), cmp.Compare(a, b)) }
	choices := make([]int, len(jobs))
	for id := range choices {
		choices[id] = id
	}
	var path []int
	for len(choices) > 0 {
		next := slices.MinFunc(choices, byRank)
		path = append(path, next)
		choices = jobs[next].successors
	}
	return path
}

// queue is a heap.Interface with the item that sorts first on top.
type queue[T any] struct {
	items   []T
	compare func(a, b T) int
}

func (q *queue[T]) Len() int           { return len(q.items) }
func (q *queue[T]) Less(a, b int) bool { return q.compare(q.items[a], q.items[b]) < 0 }
func (q *queue[T]) Swap(a, b int)      { q.items[a], q.items[b] = q.items[b], q.items[a] }
func (q *queue[T]) Push(item any)      { q.items = append(q.items, item.(T)) }
func (q *queue[T]) Pop() any {
	last := len(q.items) - 1
	item := q.items[last]
	q.items = q.items[:last]
	return item
}

type placement struct{ worker, start, end int }

type slot struct{ start, end, job int }

type runningJob struct{ end, worker, job int }

type plan struct {
	jobs       []job
	ranks      []int
	placements []placement // where each job runs
	timelines  [][]slot    // the slots of each worker, by time
}

func newPlan(jobs []job, ranks []int) *plan {
	p := &plan{jobs, ranks, make([]placement, len(jobs)), make([][]slot, workers)}
	p.scheduleAll()
	return p
}

func (p *plan) length() int {
	longest := 0
	for _, at := range p.placements {
		longest = max(longest, at.end)
	}
	return longest
}

func (p *plan) byRank(a, b int) int {
	return cmp.Or(cmp.Compare(p.ranks[b], p.ranks[a]), cmp.Compare(a, b))
}

func (p *plan) scheduleAll() {
	missing := countDependencies(p.jobs)
	ready := &queue[int]{compare: p.byRank}
	running := &queue[runningJob]{compare: func(a, b runningJob) int {
		return cmp.Or(cmp.Compare(a.end, b.end), cmp.Compare(a.worker, b.worker))
	}}
	free := &queue[int]{compare: cmp.Compare[int]}
	for id := range p.jobs {
		if missing[id] == 0 {
			heap.Push(ready, id)
		}
	}
	for worker := range workers {
		heap.Push(free, worker)
	}
	now := 0
	for {
		for ready.Len() > 0 && free.Len() > 0 {
			id := heap.Pop(ready).(int)
			worker := heap.Pop(free).(int)
			end := now + p.jobs[id].duration
			p.timelines[worker] = append(p.timelines[worker], slot{now, end, id})
			p.placements[id] = placement{worker, now, end}
			heap.Push(running, runningJob{end, worker, id})
		}
		if running.Len() == 0 {
			return
		}
		now = running.items[0].end
		for running.Len() > 0 && running.items[0].end == now {
			done := heap.Pop(running).(runningJob)
			heap.Push(free, done.worker)
			for _, successor := range p.jobs[done.job].successors {
				missing[successor]--
				if missing[successor] == 0 {
					heap.Push(ready, successor)
				}
			}
		}
	}
}

// fail fails what the worker runs now. It returns the jobs that were planned again; the one that failed is the first.
func (p *plan) fail(worker, now int) []int {
	slots := p.timelines[worker]
	at := slices.IndexFunc(slots, func(s slot) bool { return s.start <= now && now < s.end })
	if at < 0 {
		return nil
	}
	affected := p.withDependants(slots[at].job)
	slots[at].job = lost
	slots[at].end = now
	leaves := make(map[int]bool, len(affected))
	for _, id := range affected {
		leaves[id] = true
	}
	for w := range p.timelines {
		p.timelines[w] = slices.DeleteFunc(p.timelines[w], func(s slot) bool { return leaves[s.job] })
	}
	// A job ranks above all that depends on it, so its own dependencies are always placed first.
	for _, id := range slices.SortedFunc(slices.Values(affected), p.byRank) {
		earliest := now
		if id == affected[0] {
			earliest += coolDown
		}
		p.placeInGap(&p.jobs[id], earliest)
	}
	return affected
}

func (p *plan) withDependants(id int) []int {
	found := []int{id}
	seen := map[int]bool{id: true}
	for next := 0; next < len(found); next++ {
		for _, successor := range p.jobs[found[next]].successors {
			if seen[successor] {
				continue
			}
			seen[successor] = true
			found = append(found, successor)
		}
	}
	return found
}

func (p *plan) placeInGap(j *job, notBefore int) {
	earliest := notBefore
	for _, dependency := range j.dependencies {
		earliest = max(earliest, p.placements[dependency].end)
	}
	best, bestAt := placement{worker: lost}, 0
	for worker, slots := range p.timelines {
		start := earliest
		at := sort.Search(len(slots), func(n int) bool { return slots[n].end > earliest })
		for at < len(slots) && slots[at].start < start+j.duration {
			start = slots[at].end
			at++
		}
		if best.worker == lost || start < best.start {
			best, bestAt = placement{worker, start, start + j.duration}, at
		}
	}
	p.timelines[best.worker] = slices.Insert(p.timelines[best.worker], bestAt, slot{best.start, best.end, j.id})
	p.placements[j.id] = best
}

func (p *plan) hashPlacements(hash *lib.Hash) {
	for _, at := range p.placements {
		hash.AddInt(at.worker)
		hash.AddInt(at.start)
	}
}

func main() {
	lib.Run(func(i int) uint32 {
		hash := lib.NewHash()
		rng := lib.NewRng(uint32(i))
		for range graphs {
			jobs := drawJobs(rng)
			ranks := rankJobs(jobs)
			path := criticalPath(jobs, ranks)
			hash.AddInt(ranks[path[0]])
			for _, id := range path {
				hash.AddInt(id)
			}

			p := newPlan(jobs, ranks)
			firstLength := p.length()
			hash.AddInt(firstLength)
			p.hashPlacements(hash)
			now := 0
			for range failures {
				now += 1 + rng.Below(firstLength/failures)
				replanned := p.fail(rng.Below(workers), now)
				hash.AddInt(len(replanned))
				if len(replanned) == 0 {
					continue
				}
				hash.AddInt(replanned[0])
				hash.AddInt(p.length())
			}
			p.hashPlacements(hash)
		}
		return hash.Value()
	})
}
