package main

const replacement = 0xfffd

// decodeUTF8 replaces every maximal subpart of a bad sequence with one U+FFFD, and counts them.
func decodeUTF8(bytes []byte) (codePoints []uint32, replacements int) {
	codePoints = make([]uint32, 0, len(bytes))
	at := 0
	for at < len(bytes) {
		lead := bytes[at]
		at++
		if lead < 0x80 {
			codePoints = append(codePoints, uint32(lead))
			continue
		}
		missing := 0
		codePoint := uint32(0)
		// What the next byte may be.
		low, high := byte(0x80), byte(0xbf)
		switch {
		case lead >= 0xc2 && lead <= 0xdf:
			missing = 1
			codePoint = uint32(lead & 0x1f)
		case lead >= 0xe0 && lead <= 0xef:
			missing = 2
			codePoint = uint32(lead & 0x0f)
			if lead == 0xe0 {
				low = 0xa0
			}
			if lead == 0xed {
				high = 0x9f
			}
		case lead >= 0xf0 && lead <= 0xf4:
			missing = 3
			codePoint = uint32(lead & 0x07)
			if lead == 0xf0 {
				low = 0x90
			}
			if lead == 0xf4 {
				high = 0x8f
			}
		default:
			codePoints = append(codePoints, replacement)
			replacements++
			continue
		}
		for missing > 0 && at < len(bytes) && bytes[at] >= low && bytes[at] <= high {
			codePoint = codePoint<<6 | uint32(bytes[at]&0x3f)
			at++
			missing--
			low, high = 0x80, 0xbf
		}
		if missing > 0 {
			codePoint = replacement
			replacements++
		}
		codePoints = append(codePoints, codePoint)
	}
	return codePoints, replacements
}

func appendUTF8(out []byte, codePoint uint32) []byte {
	switch {
	case codePoint < 0x80:
		return append(out, byte(codePoint))
	case codePoint < 0x800:
		return append(out, byte(0xc0|codePoint>>6), byte(0x80|codePoint&0x3f))
	case codePoint < 0x10000:
		return append(out, byte(0xe0|codePoint>>12), byte(0x80|codePoint>>6&0x3f), byte(0x80|codePoint&0x3f))
	default:
		return append(out,
			byte(0xf0|codePoint>>18), byte(0x80|codePoint>>12&0x3f), byte(0x80|codePoint>>6&0x3f), byte(0x80|codePoint&0x3f))
	}
}

func appendUnit(out []byte, unit uint32) []byte { return append(out, byte(unit), byte(unit>>8)) }

// encodeUTF16 writes little-endian.
func encodeUTF16(codePoints []uint32) []byte {
	out := make([]byte, 0, len(codePoints)*4)
	for _, codePoint := range codePoints {
		if codePoint < 0x10000 {
			out = appendUnit(out, codePoint)
			continue
		}
		offset := codePoint - 0x10000
		out = appendUnit(out, 0xd800|offset>>10)
		out = appendUnit(out, 0xdc00|offset&0x3ff)
	}
	return out
}

// utf16ToUTF8 is for well-formed little-endian UTF-16.
func utf16ToUTF8(bytes []byte) []byte {
	out := make([]byte, 0, len(bytes)/2*3)
	at := 0
	readUnit := func() uint32 {
		unit := uint32(bytes[at]) | uint32(bytes[at+1])<<8
		at += 2
		return unit
	}
	for at < len(bytes) {
		codePoint := readUnit()
		if codePoint >= 0xd800 && codePoint <= 0xdbff {
			codePoint = 0x10000 + (codePoint&0x3ff)<<10 + readUnit()&0x3ff
		}
		out = appendUTF8(out, codePoint)
	}
	return out
}
