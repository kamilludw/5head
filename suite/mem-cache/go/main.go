package main

import lib "fivehead/lib/go"

const (
	capacity = 400_000
	keyCount = 1_000_000
)

type profile struct {
	segments []int
	bidCents int
	seenAt   int
}

type entry struct {
	key          int
	value        profile
	expiresAt    int
	newer, older *entry
}

type cache struct {
	hits, misses, expired, evicted int

	capacity       int
	entries        map[int]*entry
	newest, oldest *entry
}

func newCache(capacity int) *cache {
	return &cache{capacity: capacity, entries: map[int]*entry{}}
}

func (c *cache) get(key, now int) (profile, bool) {
	e, ok := c.entries[key]
	if !ok {
		c.misses++
		return profile{}, false
	}
	if e.expiresAt <= now {
		c.remove(e)
		c.expired++
		c.misses++
		return profile{}, false
	}
	c.hits++
	c.unlink(e)
	c.linkNewest(e)
	return e.value, true
}

func (c *cache) put(key int, value profile, expiresAt int) {
	if e, ok := c.entries[key]; ok {
		e.value = value
		e.expiresAt = expiresAt
		c.unlink(e)
		c.linkNewest(e)
		return
	}
	e := &entry{key: key, value: value, expiresAt: expiresAt}
	c.entries[key] = e
	c.linkNewest(e)
	if len(c.entries) > c.capacity {
		c.remove(c.oldest)
		c.evicted++
	}
}

func (c *cache) delete(key int) {
	if e, ok := c.entries[key]; ok {
		c.remove(e)
	}
}

// sweep removes what has expired among the limit oldest entries.
func (c *cache) sweep(now, limit int) {
	e := c.oldest
	for i := 0; i < limit && e != nil; i++ {
		next := e.newer
		if e.expiresAt <= now {
			c.remove(e)
			c.expired++
		}
		e = next
	}
}

func (c *cache) newestKeys(limit int) []int {
	var keys []int
	for e := c.newest; e != nil && len(keys) < limit; e = e.older {
		keys = append(keys, e.key)
	}
	return keys
}

func (c *cache) remove(e *entry) {
	delete(c.entries, e.key)
	c.unlink(e)
}

func (c *cache) unlink(e *entry) {
	if e.newer == nil {
		c.newest = e.older
	} else {
		e.newer.older = e.older
	}
	if e.older == nil {
		c.oldest = e.newer
	} else {
		e.older.newer = e.newer
	}
}

func (c *cache) linkNewest(e *entry) {
	e.newer = nil
	e.older = c.newest
	if c.newest == nil {
		c.oldest = e
	} else {
		c.newest.newer = e
	}
	c.newest = e
}

func drawKey(rng *lib.Rng) int {
	u := rng.Float()
	return int(u * u * keyCount)
}

func drawProfile(rng *lib.Rng, now int) profile {
	segments := make([]int, rng.Below(4)+2)
	for i := range segments {
		segments[i] = rng.Below(5000)
	}
	return profile{segments: segments, bidCents: rng.Below(2000), seenAt: now}
}

func (c *cache) putNew(rng *lib.Rng, key, now int) {
	p := drawProfile(rng, now)
	c.put(key, p, now+50_000+rng.Below(1_000_000))
}

func main() {
	c := newCache(capacity)
	now := 0
	setup := lib.NewRng(1)
	for range 600_000 {
		now++
		c.putNew(setup, drawKey(setup), now)
	}

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i + 100))
		hash := lib.NewHash()
		for n := 1; n <= 100_000; n++ {
			now++
			key := drawKey(rng)
			switch action := rng.Below(20); {
			case action < 14:
				p, ok := c.get(key, now)
				if !ok {
					c.putNew(rng, key, now)
					break
				}
				hash.AddInt(p.bidCents)
				hash.AddInt(p.seenAt)
				for _, segment := range p.segments {
					hash.AddInt(segment)
				}
			case action < 19:
				c.putNew(rng, key, now)
			default:
				c.delete(key)
			}
			if n%10_000 == 0 {
				c.sweep(now, 5000)
			}
		}
		for _, n := range []int{len(c.entries), c.hits, c.misses, c.expired, c.evicted} {
			hash.AddInt(n)
		}
		for _, key := range c.newestKeys(1000) {
			hash.AddInt(key)
		}
		return hash.Value()
	})
}
