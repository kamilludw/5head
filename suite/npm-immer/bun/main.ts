import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { hashCampaign } from '../ts/campaign.ts'
import { drawAction } from '../ts/draw.ts'
import { reduce } from './actions.ts'
import { planWeeks } from './calendar.ts'
import { type Patch, applyPatches, diff } from './patches.ts'
import { makeState } from './state.ts'

const CAMPAIGNS = 200
const ACTIONS = 400
const PLANS = 20

function hashPatches(hash: Hash, patches: Patch[]): void {
  for (const { op, path } of patches) {
    hash.addString(op)
    hash.addString(path.join('/'))
  }
}

const base = makeState(new Rng(1), CAMPAIGNS)

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  let state = base
  // A second client, which sees nothing but the patches.
  let replica = base
  const undo: Patch[][] = []
  for (let n = 0; n < ACTIONS; n++) {
    let patches = rng.below(6) === 0 ? undo.pop() : undefined
    if (patches === undefined) {
      const next = reduce(state, drawAction(rng, state))
      patches = diff(state, next)
      undo.push(diff(next, state))
      state = next
    } else {
      state = applyPatches(state, patches)
    }
    replica = applyPatches(replica, patches)
    hashPatches(hash, patches)
  }

  const changed = replica.order.map((id) => replica.campaigns[id]!).filter((campaign) => campaign !== base.campaigns[campaign.id])
  hash.add(changed.length)
  for (const campaign of changed) hashCampaign(hash, campaign)
  for (const campaign of changed.slice(0, PLANS)) {
    for (const { name, days, cents } of planWeeks(campaign)) {
      hash.addString(name)
      hash.add(days)
      hash.add(cents)
    }
  }
  return hash.value
})
