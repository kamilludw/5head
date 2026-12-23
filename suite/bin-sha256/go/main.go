package main

import (
	"math/bits"

	lib "fivehead/lib/go"
)

const (
	dataSize = 1_048_576
	digests  = 2000

	blockSize  = 64
	digestSize = 32
)

var lengthLimits = [...]int{64, 512, 4096, 16_384}

var initialState = [8]uint32{0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19}

var roundConstants = [64]uint32{
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

func rotateRight(x uint32, n int) uint32 { return bits.RotateLeft32(x, -n) }

func readWord(bytes []byte) uint32 {
	return uint32(bytes[0])<<24 | uint32(bytes[1])<<16 | uint32(bytes[2])<<8 | uint32(bytes[3])
}

func writeWord(bytes []byte, word uint32) {
	bytes[0] = byte(word >> 24)
	bytes[1] = byte(word >> 16)
	bytes[2] = byte(word >> 8)
	bytes[3] = byte(word)
}

type hasher struct {
	state  [8]uint32
	rest   [blockSize]byte // the bytes that did not fill a block yet
	used   int
	length uint64
}

func newHasher() *hasher { return &hasher{state: initialState} }

func (h *hasher) update(bytes []byte) {
	h.length += uint64(len(bytes))
	if h.used > 0 {
		n := copy(h.rest[h.used:], bytes)
		h.used += n
		if h.used < blockSize {
			return
		}
		h.compress(h.rest[:])
		bytes = bytes[n:]
	}
	for len(bytes) >= blockSize {
		h.compress(bytes[:blockSize])
		bytes = bytes[blockSize:]
	}
	h.used = copy(h.rest[:], bytes)
}

// digest ends the message; the hasher is of no use afterwards.
func (h *hasher) digest() [digestSize]byte {
	h.rest[h.used] = 0x80
	clear(h.rest[h.used+1:])
	if h.used+1 > blockSize-8 {
		h.compress(h.rest[:])
		clear(h.rest[:])
	}
	bitLength := h.length * 8
	writeWord(h.rest[blockSize-8:], uint32(bitLength>>32))
	writeWord(h.rest[blockSize-4:], uint32(bitLength))
	h.compress(h.rest[:])

	var digest [digestSize]byte
	for n, word := range h.state {
		writeWord(digest[4*n:], word)
	}
	return digest
}

func (h *hasher) compress(block []byte) {
	var w [64]uint32
	for t := range 16 {
		w[t] = readWord(block[4*t:])
	}
	for t := 16; t < 64; t++ {
		early, late := w[t-15], w[t-2]
		s0 := rotateRight(early, 7) ^ rotateRight(early, 18) ^ early>>3
		s1 := rotateRight(late, 17) ^ rotateRight(late, 19) ^ late>>10
		w[t] = w[t-16] + s0 + w[t-7] + s1
	}

	s := &h.state
	a, b, c, d, e, f, g, hh := s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]
	for t := range 64 {
		s1 := rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
		choice := (e & f) ^ (^e & g)
		t1 := hh + s1 + choice + roundConstants[t] + w[t]
		s0 := rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
		majority := (a & b) ^ (a & c) ^ (b & c)
		t2 := s0 + majority
		hh = g
		g = f
		f = e
		e = d + t1
		d = c
		c = b
		b = a
		a = t1 + t2
	}
	s[0] += a
	s[1] += b
	s[2] += c
	s[3] += d
	s[4] += e
	s[5] += f
	s[6] += g
	s[7] += hh
}

func sha256(message []byte) [digestSize]byte {
	h := newHasher()
	h.update(message)
	return h.digest()
}

func hmacSha256(key, message []byte) [digestSize]byte {
	var innerKey, outerKey [blockSize]byte
	if len(key) > blockSize {
		digest := sha256(key)
		key = digest[:]
	}
	copy(innerKey[:], key)
	copy(outerKey[:], key)
	for n := range blockSize {
		innerKey[n] ^= 0x36
		outerKey[n] ^= 0x5c
	}
	inner := newHasher()
	inner.update(innerKey[:])
	inner.update(message)
	digest := inner.digest()
	outer := newHasher()
	outer.update(outerKey[:])
	outer.update(digest[:])
	return outer.digest()
}

func makeData() []byte {
	rng := lib.NewRng(1)
	data := make([]byte, dataSize)
	for n := range data {
		data[n] = byte(rng.Next() >> 24)
	}
	return data
}

func drawSlice(rng *lib.Rng, data []byte, length int) []byte {
	from := rng.Below(len(data) - length)
	return data[from : from+length]
}

func main() {
	data := makeData()

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range digests {
			limit := lengthLimits[rng.Below(len(lengthLimits))]
			message := drawSlice(rng, data, rng.Below(limit))
			var digest [digestSize]byte
			if rng.Below(2) == 1 {
				key := drawSlice(rng, data, 1+rng.Below(100))
				digest = hmacSha256(key, message)
			} else {
				digest = sha256(message)
			}
			hash.AddBytes(digest[:])
		}
		return hash.Value()
	})
}
