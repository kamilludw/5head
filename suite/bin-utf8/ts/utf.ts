export const REPLACEMENT = 0xfffd

export type Decoded = { codePoints: Uint32Array; replacements: number }

/** Replaces every maximal subpart of a bad sequence with one U+FFFD. */
export function decodeUtf8(bytes: Uint8Array): Decoded {
  const codePoints = new Uint32Array(bytes.length)
  let count = 0
  let replacements = 0
  let at = 0
  while (at < bytes.length) {
    const lead = bytes[at++]!
    if (lead < 0x80) {
      codePoints[count++] = lead
      continue
    }
    let missing = 0
    let codePoint = 0
    // What the next byte may be.
    let low = 0x80
    let high = 0xbf
    if (lead >= 0xc2 && lead <= 0xdf) {
      missing = 1
      codePoint = lead & 0x1f
    } else if (lead >= 0xe0 && lead <= 0xef) {
      missing = 2
      codePoint = lead & 0x0f
      if (lead === 0xe0) low = 0xa0
      if (lead === 0xed) high = 0x9f
    } else if (lead >= 0xf0 && lead <= 0xf4) {
      missing = 3
      codePoint = lead & 0x07
      if (lead === 0xf0) low = 0x90
      if (lead === 0xf4) high = 0x8f
    } else {
      codePoints[count++] = REPLACEMENT
      replacements++
      continue
    }
    while (missing > 0 && at < bytes.length && bytes[at]! >= low && bytes[at]! <= high) {
      codePoint = (codePoint << 6) | (bytes[at]! & 0x3f)
      at++
      missing--
      low = 0x80
      high = 0xbf
    }
    if (missing > 0) {
      codePoint = REPLACEMENT
      replacements++
    }
    codePoints[count++] = codePoint
  }
  return { codePoints: codePoints.subarray(0, count), replacements }
}

/** Returns where the next code point goes. */
export function writeUtf8(out: Uint8Array, at: number, codePoint: number): number {
  if (codePoint < 0x80) {
    out[at++] = codePoint
  } else if (codePoint < 0x800) {
    out[at++] = 0xc0 | (codePoint >> 6)
    out[at++] = 0x80 | (codePoint & 0x3f)
  } else if (codePoint < 0x10000) {
    out[at++] = 0xe0 | (codePoint >> 12)
    out[at++] = 0x80 | ((codePoint >> 6) & 0x3f)
    out[at++] = 0x80 | (codePoint & 0x3f)
  } else {
    out[at++] = 0xf0 | (codePoint >> 18)
    out[at++] = 0x80 | ((codePoint >> 12) & 0x3f)
    out[at++] = 0x80 | ((codePoint >> 6) & 0x3f)
    out[at++] = 0x80 | (codePoint & 0x3f)
  }
  return at
}

function writeUnit(out: Uint8Array, at: number, unit: number): number {
  out[at] = unit & 0xff
  out[at + 1] = unit >> 8
  return at + 2
}

/** Little-endian. */
export function encodeUtf16(codePoints: Uint32Array): Uint8Array {
  const out = new Uint8Array(codePoints.length * 4)
  let end = 0
  for (const codePoint of codePoints) {
    if (codePoint < 0x10000) {
      end = writeUnit(out, end, codePoint)
    } else {
      const offset = codePoint - 0x10000
      end = writeUnit(out, end, 0xd800 | (offset >> 10))
      end = writeUnit(out, end, 0xdc00 | (offset & 0x3ff))
    }
  }
  return out.subarray(0, end)
}

/** For well-formed little-endian UTF-16. */
export function utf16ToUtf8(bytes: Uint8Array): Uint8Array {
  const out = new Uint8Array((bytes.length / 2) * 3)
  let end = 0
  let at = 0
  const readUnit = () => {
    const unit = bytes[at]! | (bytes[at + 1]! << 8)
    at += 2
    return unit
  }
  while (at < bytes.length) {
    let codePoint = readUnit()
    if (codePoint >= 0xd800 && codePoint <= 0xdbff) {
      codePoint = 0x10000 + ((codePoint & 0x3ff) << 10) + (readUnit() & 0x3ff)
    }
    end = writeUtf8(out, end, codePoint)
  }
  return out.subarray(0, end)
}
