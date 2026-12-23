import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { CLASSES, classOf } from '../ts/classes.ts'
import { SOURCE, WINDOW, makeSource } from '../ts/source.ts'
import { REPLACEMENT } from '../ts/utf.ts'

// Without `ignoreBOM` a U+FEFF at the start of the bytes would be dropped.
const decoder = new TextDecoder('utf-8', { ignoreBOM: true })

function countClasses(text: string): number[] {
  const counts = new Array<number>(CLASSES).fill(0)
  for (const char of text) counts[classOf(char.codePointAt(0)!)]!++
  return counts
}

function countOf(needle: string, bytes: Buffer): number {
  let count = 0
  for (let at = bytes.indexOf(needle); at !== -1; at = bytes.indexOf(needle, at + 1)) count++
  return count
}

const source = Buffer.from(makeSource(new Rng(1)))

run((i) => {
  const start = new Rng(i).below(SOURCE - WINDOW + 1)
  const bytes = source.subarray(start, start + WINDOW)
  const text = decoder.decode(bytes)
  const counts = countClasses(text)
  const utf16 = Buffer.from(text, 'utf16le')
  const utf8 = Buffer.from(utf16.toString('utf16le'))

  const hash = new Hash()
  // The decoder does not say how many it replaced, and some U+FFFD were in the bytes from the start.
  hash.add(counts[classOf(REPLACEMENT)]! - countOf(String.fromCodePoint(REPLACEMENT), bytes))
  for (const count of counts) hash.add(count)
  hash.add(utf16.length)
  if (i % 8 === 7) hash.addBytes(utf8)
  else hash.add(utf8.length)
  return hash.value
})
