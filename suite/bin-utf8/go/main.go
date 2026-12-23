package main

import (
	lib "fivehead/lib/go"
)

const (
	sourceSize = 12_000_000
	windowSize = 4_000_000
	classCount = 11
)

func drawRun(rng *lib.Rng) []uint32 {
	kind := rng.Below(20)
	var length int
	var next func() int
	switch {
	case kind < 12:
		length = 4 + rng.Below(12)
		next = func() int { return 0x20 + rng.Below(95) }
	case kind < 16:
		length = 1 + rng.Below(4)
		next = func() int { return 0x80 + rng.Below(0x780) }
	case kind < 19:
		length = 1 + rng.Below(6)
		next = func() int {
			codePoint := 0x800 + rng.Below(0xf000)
			if codePoint >= 0xd800 {
				codePoint += 0x800
			}
			return codePoint
		}
	default:
		length = 1 + rng.Below(3)
		next = func() int { return 0x10000 + rng.Below(0x100000) }
	}
	codePoints := make([]uint32, length)
	for i := range codePoints {
		codePoints[i] = uint32(next())
	}
	return codePoints
}

func drawDamage(rng *lib.Rng) []byte {
	between := func(first, count int) byte { return byte(first + rng.Below(count)) }
	next := func() byte { return between(0x80, 64) }
	switch rng.Below(8) {
	case 0:
		return []byte{next()}
	case 1:
		return []byte{0xe1, next()}
	case 2:
		return []byte{0xf1, next(), next()}
	case 3:
		return []byte{0xc0, next()}
	case 4:
		return []byte{0xe0, between(0x80, 32), next()}
	case 5:
		return []byte{0xed, between(0xa0, 32), next()}
	case 6:
		return []byte{0xf4, between(0x90, 48), next(), next()}
	default:
		return []byte{between(0xf5, 11)}
	}
}

func makeSource(rng *lib.Rng) []byte {
	var bytes []byte
	for len(bytes) < sourceSize {
		for _, codePoint := range drawRun(rng) {
			bytes = appendUTF8(bytes, codePoint)
		}
		if rng.Below(8) == 0 {
			bytes = append(bytes, drawDamage(rng)...)
		}
	}
	return bytes
}

func classOf(codePoint uint32) int {
	switch {
	case codePoint == ' ':
		return 0
	case codePoint >= '0' && codePoint <= '9':
		return 1
	case codePoint >= 'A' && codePoint <= 'Z':
		return 2
	case codePoint >= 'a' && codePoint <= 'z':
		return 3
	case codePoint < 0x80:
		return 4
	case codePoint < 0x100:
		return 5
	case codePoint < 0x800:
		return 6
	case codePoint == replacement:
		return 7
	case codePoint >= 0xe000 && codePoint <= 0xf8ff:
		return 8
	case codePoint < 0x10000:
		return 9
	default:
		return 10
	}
}

func countClasses(codePoints []uint32) [classCount]int {
	var counts [classCount]int
	for _, codePoint := range codePoints {
		counts[classOf(codePoint)]++
	}
	return counts
}

func main() {
	source := makeSource(lib.NewRng(1))

	lib.Run(func(i int) uint32 {
		start := lib.NewRng(uint32(i)).Below(sourceSize - windowSize + 1)
		codePoints, replacements := decodeUTF8(source[start : start+windowSize])
		counts := countClasses(codePoints)
		utf16 := encodeUTF16(codePoints)
		utf8 := utf16ToUTF8(utf16)

		hash := lib.NewHash()
		hash.AddInt(replacements)
		for _, count := range counts {
			hash.AddInt(count)
		}
		hash.AddInt(len(utf16))
		if i%8 == 7 {
			hash.AddBytes(utf8)
		} else {
			hash.AddInt(len(utf8))
		}
		return hash.Value()
	})
}
