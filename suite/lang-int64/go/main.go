package main

import (
	"encoding/binary"
	"math/bits"
	"slices"

	lib "fivehead/lib/go"
)

const (
	bufferBytes = 524_288
	blocks      = 8000
	blockBytes  = 256
	keys        = 160_000
	bucketCount = 64
	idCount     = 500_000
	nodeCount   = 4

	prime1    = 0x9e3779b185ebca87
	prime2    = 0xc2b2ae3d27d4eb4f
	prime3    = 0x165667b19e3779f9
	prime4    = 0x85ebca77c2b2ae63
	prime5    = 0x27d4eb2f165667c5
	fnvOffset = 0xcbf29ce484222325
	fnvPrime  = 0x100000001b3

	clockStart   = 1_700_000_000_000
	timeShift    = 22
	nodeShift    = 12
	nodeMask     = 1023
	sequenceMask = 4095
)

var clockSteps = [4]int64{-2, 1, 2, 3}

type splitMix64 struct{ state uint64 }

func (s *splitMix64) next() uint64 {
	s.state += 0x9e3779b97f4a7c15
	z := s.state
	z = (z ^ z>>30) * 0xbf58476d1ce4e5b9
	z = (z ^ z>>27) * 0x94d049bb133111eb
	return z ^ z>>31
}

func mixLane(lane, word uint64) uint64 {
	return bits.RotateLeft64(lane+word*prime2, 31) * prime1
}

func mergeLane(hash, lane uint64) uint64 {
	return (hash^mixLane(0, lane))*prime1 + prime4
}

func xxHash64(data []byte, seed uint64) uint64 {
	length := uint64(len(data))
	var hash uint64
	if len(data) >= 32 {
		a := seed + prime1
		a += prime2
		b := seed + prime2
		c := seed
		d := seed - prime1
		for ; len(data) >= 32; data = data[32:] {
			a = mixLane(a, binary.LittleEndian.Uint64(data))
			b = mixLane(b, binary.LittleEndian.Uint64(data[8:]))
			c = mixLane(c, binary.LittleEndian.Uint64(data[16:]))
			d = mixLane(d, binary.LittleEndian.Uint64(data[24:]))
		}
		hash = bits.RotateLeft64(a, 1) + bits.RotateLeft64(b, 7) + bits.RotateLeft64(c, 12) + bits.RotateLeft64(d, 18)
		for _, lane := range [...]uint64{a, b, c, d} {
			hash = mergeLane(hash, lane)
		}
	} else {
		hash = seed + prime5
	}
	hash += length

	for ; len(data) >= 8; data = data[8:] {
		hash ^= mixLane(0, binary.LittleEndian.Uint64(data))
		hash = bits.RotateLeft64(hash, 27)*prime1 + prime4
	}
	if len(data) >= 4 {
		hash ^= uint64(binary.LittleEndian.Uint32(data)) * prime1
		hash = bits.RotateLeft64(hash, 23)*prime2 + prime3
		data = data[4:]
	}
	for _, b := range data {
		hash ^= uint64(b) * prime5
		hash = bits.RotateLeft64(hash, 11) * prime1
	}

	hash = (hash ^ hash>>33) * prime2
	hash = (hash ^ hash>>29) * prime3
	return hash ^ hash>>32
}

func fnv1a(data []byte) uint64 {
	hash := uint64(fnvOffset)
	for _, b := range data {
		hash = (hash ^ uint64(b)) * fnvPrime
	}
	return hash
}

// idMaker makes ids that grow with time, and never repeat for a node even if the clock goes back.
type idMaker struct{ node, time, sequence uint64 }

func (m *idMaker) next(clock uint64) uint64 {
	switch {
	case clock > m.time:
		m.time = clock
		m.sequence = 0
	case m.sequence < sequenceMask:
		m.sequence++
	default:
		m.time++
		m.sequence = 0
	}
	return m.time<<timeShift | m.node<<nodeShift | m.sequence
}

func add64(hash *lib.Hash, x uint64) {
	hash.Add(uint32(x >> 32))
	hash.Add(uint32(x))
}

func hashBlocks(hash *lib.Hash, random *splitMix64, buffer []byte) {
	digest := uint64(0)
	for range blocks {
		word := random.next()
		start := (word >> 32) % (bufferBytes - blockBytes)
		digest = xxHash64(buffer[start:start+word%blockBytes], digest)
		add64(hash, digest)
	}
}

func countKeys(hash *lib.Hash, random *splitMix64, buffer []byte) {
	var buckets [bucketCount]int
	sum := uint64(0)
	for range keys {
		word := random.next()
		start := (word >> 32) % (bufferBytes - blockBytes)
		key := fnv1a(buffer[start : start+8+word%24])
		buckets[key>>58]++
		sum += key
	}
	for _, count := range buckets {
		hash.AddInt(count)
	}
	add64(hash, sum)
}

func makeIDs(hash *lib.Hash, random *splitMix64) {
	var makers [nodeCount]idMaker
	for node := range makers {
		makers[node].node = uint64(node)
	}
	ids := make([]uint64, 0, idCount)
	clock := uint64(clockStart)
	for range idCount {
		word := random.next()
		if word>>51 == 0 {
			clock += uint64(clockSteps[word>>2&3])
		}
		ids = append(ids, makers[word&3].next(clock))
	}
	slices.Sort(ids)

	var nodes [nodeCount]struct {
		milliseconds int
		highest      uint64
	}
	fold := uint64(0)
	for _, id := range ids {
		fold = (fold ^ id) * fnvPrime
		node := &nodes[id>>nodeShift&nodeMask]
		sequence := id & sequenceMask
		if sequence == 0 {
			node.milliseconds++
		}
		node.highest = max(node.highest, sequence)
	}
	add64(hash, fold)
	for _, node := range nodes {
		hash.AddInt(node.milliseconds)
		hash.Add(uint32(node.highest))
	}
}

func main() {
	lib.Run(func(i int) uint32 {
		random := &splitMix64{uint64(i)}
		buffer := make([]byte, bufferBytes)
		for at := 0; at < bufferBytes; at += 8 {
			binary.LittleEndian.PutUint64(buffer[at:], random.next())
		}

		hash := lib.NewHash()
		hashBlocks(hash, random, buffer)
		countKeys(hash, random, buffer)
		makeIDs(hash, random)
		return hash.Value()
	})
}
