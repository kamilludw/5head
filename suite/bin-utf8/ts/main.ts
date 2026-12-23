import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { CLASSES, classOf } from './classes.ts'
import { SOURCE, WINDOW, makeSource } from './source.ts'
import { decodeUtf8, encodeUtf16, utf16ToUtf8 } from './utf.ts'

function countClasses(codePoints: Uint32Array): number[] {
  const counts = new Array<number>(CLASSES).fill(0)
  for (const codePoint of codePoints) counts[classOf(codePoint)]!++
  return counts
}

const source = makeSource(new Rng(1))

run((i) => {
  const start = new Rng(i).below(SOURCE - WINDOW + 1)
  const { codePoints, replacements } = decodeUtf8(source.subarray(start, start + WINDOW))
  const counts = countClasses(codePoints)
  const utf16 = encodeUtf16(codePoints)
  const utf8 = utf16ToUtf8(utf16)

  const hash = new Hash()
  hash.add(replacements)
  for (const count of counts) hash.add(count)
  hash.add(utf16.length)
  if (i % 8 === 7) hash.addBytes(utf8)
  else hash.add(utf8.length)
  return hash.value
})
