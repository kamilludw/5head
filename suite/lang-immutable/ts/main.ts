import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const CAMPAIGNS = 200
const STEPS = 40_000
const STEPS_PER_HASH = 2000
const UNDO_LIMIT = 50

type Creative = { readonly id: number; readonly weight: number; readonly approved: boolean }
type LineItem = {
  readonly id: number
  readonly bidCents: number
  readonly impressions: number
  readonly creatives: readonly Creative[]
}
type Campaign = {
  readonly id: number
  readonly name: string
  readonly budgetCents: number
  readonly paused: boolean
  readonly lineItems: readonly LineItem[]
}
type State = { readonly revision: number; readonly campaigns: readonly Campaign[] }

type CampaignPath = { campaign: number }
type LineItemPath = CampaignPath & { lineItem: number }
type CreativePath = LineItemPath & { creative: number }

type Action =
  | { type: 'renameCampaign'; at: CampaignPath; name: string }
  | { type: 'setBudget'; at: CampaignPath; budgetCents: number }
  | { type: 'setPaused'; at: CampaignPath; paused: boolean }
  | { type: 'addLineItem'; at: CampaignPath; lineItem: LineItem }
  | { type: 'removeLineItem'; at: LineItemPath }
  | { type: 'setBid'; at: LineItemPath; bidCents: number }
  | { type: 'deliver'; at: LineItemPath; impressions: number }
  | { type: 'addCreative'; at: LineItemPath; creative: Creative }
  | { type: 'removeCreative'; at: CreativePath }
  | { type: 'setWeight'; at: CreativePath; weight: number }
  | { type: 'approve'; at: CreativePath }

/** The same list if `update` returns the item it was given. */
function updateById<T extends { id: number }>(items: readonly T[], id: number, update: (item: T) => T): readonly T[] {
  const at = items.findIndex((item) => item.id === id)
  const item = items[at]
  if (item === undefined) return items
  const next = update(item)
  return next === item ? items : items.with(at, next)
}

/** The same list if this is its only item. */
function removeById<T extends { id: number }>(items: readonly T[], id: number): readonly T[] {
  return items.length === 1 ? items : items.filter((item) => item.id !== id)
}

function withLineItems(campaign: Campaign, lineItems: readonly LineItem[]): Campaign {
  return lineItems === campaign.lineItems ? campaign : { ...campaign, lineItems }
}

function withCreatives(lineItem: LineItem, creatives: readonly Creative[]): LineItem {
  return creatives === lineItem.creatives ? lineItem : { ...lineItem, creatives }
}

function updateCampaign(state: State, at: CampaignPath, update: (campaign: Campaign) => Campaign): State {
  const campaigns = updateById(state.campaigns, at.campaign, update)
  return campaigns === state.campaigns ? state : { ...state, revision: state.revision + 1, campaigns }
}

function updateLineItem(state: State, at: LineItemPath, update: (lineItem: LineItem) => LineItem): State {
  return updateCampaign(state, at, (campaign) =>
    withLineItems(campaign, updateById(campaign.lineItems, at.lineItem, update)),
  )
}

function updateCreative(state: State, at: CreativePath, update: (creative: Creative) => Creative): State {
  return updateLineItem(state, at, (lineItem) =>
    withCreatives(lineItem, updateById(lineItem.creatives, at.creative, update)),
  )
}

/** The same state if the action has no effect. */
function reduce(state: State, action: Action): State {
  switch (action.type) {
    case 'renameCampaign':
      return updateCampaign(state, action.at, (campaign) => ({ ...campaign, name: action.name }))
    case 'setBudget':
      return updateCampaign(state, action.at, (campaign) => ({ ...campaign, budgetCents: action.budgetCents }))
    case 'setPaused':
      return updateCampaign(state, action.at, (campaign) =>
        campaign.paused === action.paused ? campaign : { ...campaign, paused: action.paused },
      )
    case 'addLineItem':
      return updateCampaign(state, action.at, (campaign) =>
        withLineItems(campaign, [...campaign.lineItems, action.lineItem]),
      )
    case 'removeLineItem':
      return updateCampaign(state, action.at, (campaign) =>
        withLineItems(campaign, removeById(campaign.lineItems, action.at.lineItem)),
      )
    case 'setBid':
      return updateLineItem(state, action.at, (lineItem) => ({ ...lineItem, bidCents: action.bidCents }))
    case 'deliver':
      return updateLineItem(state, action.at, (lineItem) => ({
        ...lineItem,
        impressions: lineItem.impressions + action.impressions,
      }))
    case 'addCreative':
      return updateLineItem(state, action.at, (lineItem) =>
        withCreatives(lineItem, [...lineItem.creatives, action.creative]),
      )
    case 'removeCreative':
      return updateLineItem(state, action.at, (lineItem) =>
        withCreatives(lineItem, removeById(lineItem.creatives, action.at.creative)),
      )
    case 'setWeight':
      return updateCreative(state, action.at, (creative) => ({ ...creative, weight: action.weight }))
    case 'approve':
      return updateCreative(state, action.at, (creative) =>
        creative.approved ? creative : { ...creative, approved: true },
      )
  }
}

class History {
  present: State
  /** The oldest first. */
  readonly past: State[] = []
  /** The next to redo last. */
  private future: State[] = []

  constructor(first: State) {
    this.present = first
  }

  dispatch(action: Action): void {
    const next = reduce(this.present, action)
    if (next === this.present) return
    this.past.push(this.present)
    if (this.past.length > UNDO_LIMIT) this.past.shift()
    this.present = next
    this.future = []
  }

  undo(): void {
    const previous = this.past.pop()
    if (previous === undefined) return
    this.future.push(this.present)
    this.present = previous
  }

  redo(): void {
    const next = this.future.pop()
    if (next === undefined) return
    this.past.push(this.present)
    this.present = next
  }
}

class Ids {
  last: number

  constructor(last = 0) {
    this.last = last
  }

  next(): number {
    return ++this.last
  }
}

function drawFirstState(rng: Rng, ids: Ids): State {
  const campaigns = Array.from({ length: CAMPAIGNS }, () => {
    const id = ids.next()
    const budgetCents = 1000 * (1 + rng.below(500))
    const lineItems = Array.from({ length: 4 + rng.below(9) }, () => {
      const id = ids.next()
      const bidCents = 100 + rng.below(900)
      const creatives = Array.from({ length: 1 + rng.below(6) }, () => ({
        id: ids.next(),
        weight: 1 + rng.below(10),
        approved: rng.below(2) === 1,
      }))
      return { id, bidCents, impressions: 0, creatives }
    })
    return { id, name: `Campaign ${id}`, budgetCents, paused: false, lineItems }
  })
  return { revision: 0, campaigns }
}

function drawAction(rng: Rng, { campaigns }: State, ids: Ids): Action {
  const campaign = campaigns[rng.below(campaigns.length)]!
  const lineItem = campaign.lineItems[rng.below(campaign.lineItems.length)]!
  const creative = lineItem.creatives[rng.below(lineItem.creatives.length)]!
  const at = { campaign: campaign.id, lineItem: lineItem.id, creative: creative.id }
  switch (rng.below(11)) {
    case 0:
      return { type: 'renameCampaign', at, name: `Campaign ${rng.below(1000)}` }
    case 1:
      return { type: 'setBudget', at, budgetCents: 1000 * (1 + rng.below(500)) }
    case 2:
      return { type: 'setPaused', at, paused: rng.below(2) === 1 }
    case 3: {
      const id = ids.next()
      const bidCents = 100 + rng.below(900)
      const creatives = [drawCreative(rng, ids)]
      return { type: 'addLineItem', at, lineItem: { id, bidCents, impressions: 0, creatives } }
    }
    case 4:
      return { type: 'removeLineItem', at }
    case 5:
      return { type: 'setBid', at, bidCents: 100 + rng.below(900) }
    case 6:
      return { type: 'deliver', at, impressions: 1 + rng.below(1000) }
    case 7:
      return { type: 'addCreative', at, creative: drawCreative(rng, ids) }
    case 8:
      return { type: 'removeCreative', at }
    case 9:
      return { type: 'setWeight', at, weight: 1 + rng.below(10) }
    default:
      return { type: 'approve', at }
  }
}

function drawCreative(rng: Rng, ids: Ids): Creative {
  return { id: ids.next(), weight: 1 + rng.below(10), approved: false }
}

function hashState(hash: Hash, { revision, campaigns }: State): void {
  hash.add(revision)
  for (const { id, name, budgetCents, paused, lineItems } of campaigns) {
    hash.add(id)
    hash.addString(name)
    hash.add(budgetCents)
    hash.add(paused ? 1 : 0)
    hash.add(lineItems.length)
    for (const { id, bidCents, impressions, creatives } of lineItems) {
      hash.add(id)
      hash.add(bidCents)
      hash.add(impressions)
      hash.add(creatives.length)
      hash.add(creatives.reduce((sum, creative) => (creative.approved ? sum + creative.weight : sum), 0))
    }
  }
}

function hashTotals(hash: Hash, { revision, campaigns }: State): void {
  let budgetCents = 0
  let impressions = 0
  for (const campaign of campaigns) {
    budgetCents += campaign.budgetCents
    for (const lineItem of campaign.lineItems) impressions += lineItem.impressions
  }
  hash.add(revision)
  hash.add(budgetCents)
  hash.add(impressions)
}

const setupIds = new Ids()
const first = drawFirstState(new Rng(5), setupIds)

run((i) => {
  const rng = new Rng(i)
  const ids = new Ids(setupIds.last)
  const history = new History(first)
  const hash = new Hash()
  for (let step = 1; step <= STEPS; step++) {
    if (rng.below(50) === 0) {
      const undos = 1 + rng.below(60)
      const redos = rng.below(undos + 1)
      for (let n = 0; n < undos; n++) history.undo()
      for (let n = 0; n < redos; n++) history.redo()
    } else {
      history.dispatch(drawAction(rng, history.present, ids))
    }
    if (step % STEPS_PER_HASH === 0) hashState(hash, history.present)
  }
  for (const state of history.past) hashTotals(hash, state)
  return hash.value
})
