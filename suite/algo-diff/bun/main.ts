import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makeDocument, revise } from '../ts/documents.ts'

const DOCUMENTS = 8

const documents = Array.from({ length: DOCUMENTS }, (_, n) => makeDocument(n + 1))
const encoder = new TextEncoder()

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (const text of documents) {
    const revised = revise(rng, text)
    const patch = Bun.diff.createPatch(text, revised)
    const hunks = Bun.diff.parsePatch(patch).flatMap((file) => file.hunks)
    if (Bun.diff.applyPatch(text, hunks) !== revised) throw new Error('the patch does not lead to the new version')

    const edits = hunks.flatMap((hunk) => hunk.lines).filter((line) => line.startsWith('-') || line.startsWith('+'))
    hash.add(edits.length)
    for (const { oldStart, oldLines, newStart, newLines } of hunks) {
      hash.add(oldStart)
      hash.add(oldLines)
      hash.add(newStart)
      hash.add(newLines)
    }
    const bytes = encoder.encode(patch)
    hash.add(bytes.length)
    if (i % 8 === 7) hash.addBytes(bytes)
  }
  return hash.value
})
