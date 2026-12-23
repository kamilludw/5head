package main

import (
	"runtime"
	"sync"

	lib "fivehead/lib/go"
)

const (
	screenCount    = 10_000
	permitCount    = 64
	queueCapacity  = 128
	collectorCount = 16
	partCount      = 4
)

type report struct {
	screen int
	state  uint32
}

type outcome struct {
	screen int
	value  uint32
}

func mix(a, b uint32) uint32 {
	x := (a ^ b) * 0x9e3779b1
	return x ^ x>>15
}

func step(state, word uint32) uint32 {
	runtime.Gosched()
	return mix(state, word)
}

func probe(base uint32, screen int, permits chan struct{}, queue chan<- report) {
	permits <- struct{}{}
	state := mix(base, uint32(screen))
	for n := range 3 + state%4 {
		state = step(state, n)
	}
	<-permits
	queue <- report{screen, state}
}

func computePart(state, part uint32) uint32 {
	return step(step(mix(state, part), 0), 1)
}

func collect(queue <-chan report) []outcome {
	var outcomes []outcome
	for r := range queue {
		parts := make([]uint32, partCount)
		var wg sync.WaitGroup
		for part := range parts {
			wg.Go(func() { parts[part] = computePart(r.state, uint32(part)) })
		}
		wg.Wait()
		value := r.state
		for _, part := range parts {
			value = mix(value, part)
		}
		outcomes = append(outcomes, outcome{r.screen, value})
	}
	return outcomes
}

func iterate(i int) uint32 {
	base := lib.NewRng(uint32(i)).Next()
	permits := make(chan struct{}, permitCount)
	queue := make(chan report, queueCapacity)
	collected := make(chan []outcome)
	for range collectorCount {
		go func() { collected <- collect(queue) }()
	}
	var probes sync.WaitGroup
	for screen := range screenCount {
		probes.Go(func() { probe(base, screen, permits, queue) })
	}
	probes.Wait()
	close(queue)

	values := make([]uint32, screenCount)
	for range collectorCount {
		for _, o := range <-collected {
			values[o.screen] = o.value
		}
	}
	hash := lib.NewHash()
	for _, value := range values {
		hash.Add(value)
	}
	return hash.Value()
}

func main() {
	// One thread for all tasks, as in the other languages.
	runtime.GOMAXPROCS(1)
	lib.Run(iterate)
}
