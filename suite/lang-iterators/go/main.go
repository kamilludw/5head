package main

import (
	"iter"

	lib "fivehead/lib/go"
)

const (
	queries  = 400
	audience = 4000
	screens  = 250
	far      = 1_000_000
)

type pair[A, B any] struct {
	left  A
	right B
}

func rangeOf(from, to int) iter.Seq[int] {
	return func(yield func(int) bool) {
		for n := from; n < to; n++ {
			if !yield(n) {
				return
			}
		}
	}
}

func mapTo[T, U any](source iter.Seq[T], transform func(T) U) iter.Seq[U] {
	return func(yield func(U) bool) {
		for item := range source {
			if !yield(transform(item)) {
				return
			}
		}
	}
}

func filter[T any](source iter.Seq[T], test func(T) bool) iter.Seq[T] {
	return func(yield func(T) bool) {
		for item := range source {
			if test(item) && !yield(item) {
				return
			}
		}
	}
}

func flatMap[T, U any](source iter.Seq[T], expand func(T) iter.Seq[U]) iter.Seq[U] {
	return func(yield func(U) bool) {
		for item := range source {
			for inner := range expand(item) {
				if !yield(inner) {
					return
				}
			}
		}
	}
}

func takeWhile[T any](source iter.Seq[T], test func(T) bool) iter.Seq[T] {
	return func(yield func(T) bool) {
		for item := range source {
			if !test(item) || !yield(item) {
				return
			}
		}
	}
}

func zip[A, B any](left iter.Seq[A], right iter.Seq[B]) iter.Seq[pair[A, B]] {
	return func(yield func(pair[A, B]) bool) {
		next, stop := iter.Pull(right)
		defer stop()
		for item := range left {
			other, ok := next()
			if !ok || !yield(pair[A, B]{item, other}) {
				return
			}
		}
	}
}

func chunk[T any](source iter.Seq[T], size int) iter.Seq[[]T] {
	return func(yield func([]T) bool) {
		var items []T
		for item := range source {
			items = append(items, item)
			if len(items) == size {
				if !yield(items) {
					return
				}
				items = nil
			}
		}
		if len(items) > 0 {
			yield(items)
		}
	}
}

func reduce[T, R any](source iter.Seq[T], step func(R, T) R, initial R) R {
	result := initial
	for item := range source {
		result = step(result, item)
	}
	return result
}

// mix returns a scrambled number.
func mix(seed uint32, n int) uint32 {
	h := (uint32(n) ^ seed) * 0x9e3779b1
	return h ^ h>>15
}

func roll(total, n uint32) uint32 { return total*31 + n }

func add(a, b uint32) uint32 { return a + b }

func sum(items []uint32) uint32 {
	total := uint32(0)
	for _, item := range items {
		total += item
	}
	return total
}

func audienceBlocks(seed uint32, first, size int) uint32 {
	scrambled := mapTo(rangeOf(first, first+audience), func(n int) uint32 { return mix(seed, n) })
	present := filter(scrambled, func(h uint32) bool { return h%10 < 7 })
	people := mapTo(present, func(h uint32) uint32 { return h % 1000 })
	sums := mapTo(chunk(people, size), sum)
	return reduce(sums, roll, 0)
}

func openHours(seed uint32) uint32 {
	hours := flatMap(rangeOf(0, screens), func(screen int) iter.Seq[uint32] {
		open := rangeOf(5+screen%4, 20+screen%5)
		return mapTo(open, func(hour int) uint32 { return mix(seed, screen*24+hour) % 500 })
	})
	busy := filter(hours, func(people uint32) bool { return people >= 50 })
	return reduce(busy, add, 0)
}

func bidsInWindow(seed uint32, first int, end uint32) uint32 {
	times := mapTo(rangeOf(0, far), func(n int) uint32 { return uint32(n)*50 + mix(seed, n)%50 })
	bids := mapTo(rangeOf(first, first+far), func(n int) uint32 { return 100 + mix(seed, n)%900 })
	inTime := takeWhile(times, func(time uint32) bool { return time < end })
	kept := filter(zip(inTime, bids), func(p pair[uint32, uint32]) bool { return (p.left+p.right)%3 != 0 })
	return reduce(kept, func(total uint32, p pair[uint32, uint32]) uint32 { return roll(total, p.left^p.right) }, 0)
}

func main() {
	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range queries {
			seed := rng.Next()
			first := rng.Below(1_000_000)
			size := 8 + rng.Below(17)
			end := uint32(50_000 + rng.Below(100_000))
			hash.Add(audienceBlocks(seed, first, size))
			hash.Add(openHours(seed))
			hash.Add(bidsInWindow(seed, first, end))
		}
		return hash.Value()
	})
}
