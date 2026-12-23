import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makeDocument, spoil } from './documents.ts'
import { hashCampaign } from './hash.ts'
import { Campaign } from './schema.ts'

const DOCUMENTS = 12_000
const BATCH = 1500

const setup = new Rng(1)
const documents = Array.from({ length: DOCUMENTS }, (_, n) => {
  const document = makeDocument(setup, n)
  const isGood = setup.below(4) !== 0
  return { isGood, content: isGood ? document : spoil(setup, document) }
})

run((i) => {
  const hash = new Hash()
  const from = new Rng(i).below(DOCUMENTS - BATCH + 1)
  for (const [n, { isGood, content }] of documents.slice(from, from + BATCH).entries()) {
    const { success, data, error } = Campaign.safeParse(content)
    if (success !== isGood) throw new Error(`document ${from + n} should be ${isGood ? 'accepted' : 'rejected'}`)
    if (success) {
      hashCampaign(hash, data)
      continue
    }
    hash.add(n)
    for (const { path, code } of error.issues) {
      hash.addString(path.join('.'))
      hash.addString(code)
    }
  }
  return hash.value
})
