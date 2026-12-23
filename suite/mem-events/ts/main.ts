import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const SETUP_EVENTS = 400_000
const SNAPSHOT_EVERY = 40_000
const NEW_EVENTS = 2000
const REPLAYS = 30
const TOP_ACCOUNTS = 5
const SAMPLES = 100

/** `at` is in seconds. */
type LogEvent =
  | { kind: 'accountOpened'; at: number; account: number; name: string; creditCents: number }
  | { kind: 'campaignCreated'; at: number; campaign: number; account: number; name: string; budgetCents: number }
  | { kind: 'deposited'; at: number; account: number; cents: number }
  | { kind: 'paused'; at: number; campaign: number }
  | { kind: 'resumed'; at: number; campaign: number }
  | { kind: 'budgetMoved'; at: number; from: number; to: number; cents: number }
  | { kind: 'refunded'; at: number; campaign: number; cents: number }
  | { kind: 'played'; at: number; campaign: number; screen: number; cents: number; impressions: number }

type Account = {
  id: number
  name: string
  creditCents: number
  balanceCents: number
  spentCents: number
  campaigns: number[]
}

type Campaign = {
  id: number
  account: number
  name: string
  budgetCents: number
  spentCents: number
  impressions: number
  plays: number
  refused: number
  lastPlayAt: number
  lastScreen: number
  pausedAt: number | null
  pausedSeconds: number
}

class State {
  readonly accounts = new Map<number, Account>()
  readonly campaigns = new Map<number, Campaign>()
  ignored = 0

  copy(): State {
    const copy = new State()
    for (const [id, account] of this.accounts) copy.accounts.set(id, { ...account, campaigns: [...account.campaigns] })
    for (const [id, campaign] of this.campaigns) copy.campaigns.set(id, { ...campaign })
    copy.ignored = this.ignored
    return copy
  }

  account(id: number): Account {
    return this.accounts.get(id)!
  }

  campaign(id: number): Campaign {
    return this.campaigns.get(id)!
  }

  apply(event: LogEvent): void {
    switch (event.kind) {
      case 'accountOpened': {
        const { account: id, name, creditCents } = event
        this.accounts.set(id, { id, name, creditCents, balanceCents: 0, spentCents: 0, campaigns: [] })
        break
      }
      case 'campaignCreated': {
        const { campaign: id, account, name, budgetCents } = event
        this.campaigns.set(id, {
          id,
          account,
          name,
          budgetCents,
          spentCents: 0,
          impressions: 0,
          plays: 0,
          refused: 0,
          lastPlayAt: 0,
          lastScreen: 0,
          pausedAt: null,
          pausedSeconds: 0,
        })
        this.account(account).campaigns.push(id)
        break
      }
      case 'deposited':
        this.account(event.account).balanceCents += event.cents
        break
      case 'paused': {
        const campaign = this.campaign(event.campaign)
        if (campaign.pausedAt === null) campaign.pausedAt = event.at
        else this.ignored++
        break
      }
      case 'resumed': {
        const campaign = this.campaign(event.campaign)
        if (campaign.pausedAt === null) {
          this.ignored++
          break
        }
        campaign.pausedSeconds += event.at - campaign.pausedAt
        campaign.pausedAt = null
        break
      }
      case 'budgetMoved': {
        const from = this.campaign(event.from)
        const cents = Math.min(event.cents, from.budgetCents - from.spentCents)
        from.budgetCents -= cents
        this.campaign(event.to).budgetCents += cents
        break
      }
      case 'refunded': {
        const campaign = this.campaign(event.campaign)
        const account = this.account(campaign.account)
        const cents = Math.min(event.cents, campaign.spentCents)
        campaign.spentCents -= cents
        account.spentCents -= cents
        account.balanceCents += cents
        break
      }
      case 'played': {
        const { at, screen, cents, impressions } = event
        const campaign = this.campaign(event.campaign)
        const account = this.account(campaign.account)
        const isOverBudget = campaign.spentCents + cents > campaign.budgetCents
        if (campaign.pausedAt !== null || isOverBudget || account.balanceCents - cents < -account.creditCents) {
          campaign.refused++
          break
        }
        campaign.spentCents += cents
        campaign.impressions += impressions
        campaign.plays++
        campaign.lastPlayAt = at
        campaign.lastScreen = screen
        account.spentCents += cents
        account.balanceCents -= cents
        break
      }
    }
  }
}

/** The state after the first `events` events. */
type Snapshot = { events: number; state: State }

class EventStore {
  readonly live = new State()
  private readonly log: LogEvent[] = []
  private readonly snapshots: Snapshot[] = [{ events: 0, state: new State() }]

  get lastAt(): number {
    return this.log.at(-1)?.at ?? 0
  }

  append(event: LogEvent): void {
    this.log.push(event)
    this.live.apply(event)
    if (this.log.length % SNAPSHOT_EVERY === 0) this.snapshots.push({ events: this.log.length, state: this.live.copy() })
  }

  stateAt(time: number): State {
    const end = countWhile(this.log, (event) => event.at <= time)
    const snapshot = this.snapshots[countWhile(this.snapshots, ({ events }) => events <= end) - 1]!
    const state = snapshot.state.copy()
    for (let n = snapshot.events; n < end; n++) state.apply(this.log[n]!)
    return state
  }
}

/** How many items at the start of the list pass, by binary search; none may pass after one that does not. */
function countWhile<T>(items: T[], passes: (item: T) => boolean): number {
  let low = 0
  let high = items.length
  while (low < high) {
    const mid = (low + high) >> 1
    if (passes(items[mid]!)) low = mid + 1
    else high = mid
  }
  return low
}

function openAccount(rng: Rng, at: number, state: State): LogEvent {
  const account = state.accounts.size + 1
  return { kind: 'accountOpened', at, account, name: `account ${account}`, creditCents: rng.below(50_000) }
}

function createCampaign(rng: Rng, at: number, state: State): LogEvent {
  const campaign = state.campaigns.size + 1
  const account = 1 + rng.below(state.accounts.size)
  return { kind: 'campaignCreated', at, campaign, account, name: `campaign ${campaign}`, budgetCents: 2000 + rng.below(10_000) }
}

function drawEvent(rng: Rng, at: number, state: State): LogEvent {
  const k = rng.below(1000)
  if (k < 5) return openAccount(rng, at, state)
  if (k < 30) return createCampaign(rng, at, state)
  if (k < 70) {
    const account = 1 + rng.below(state.accounts.size)
    return { kind: 'deposited', at, account, cents: 1000 + rng.below(6000) }
  }
  const campaign = 1 + rng.below(state.campaigns.size)
  if (k < 80) return { kind: 'paused', at, campaign }
  if (k < 100) return { kind: 'resumed', at, campaign }
  if (k < 120) {
    const siblings = state.account(state.campaign(campaign).account).campaigns
    const to = siblings[rng.below(siblings.length)]!
    return { kind: 'budgetMoved', at, from: campaign, to, cents: 1 + rng.below(3000) }
  }
  if (k < 140) return { kind: 'refunded', at, campaign, cents: 1 + rng.below(500) }
  const screen = 1 + rng.below(100_000)
  const cents = 1 + rng.below(300)
  return { kind: 'played', at, campaign, screen, cents, impressions: 1 + rng.below(200) }
}

function appendNext(store: EventStore, rng: Rng, draw: (rng: Rng, at: number, state: State) => LogEvent): void {
  const at = store.lastAt + 1 + rng.below(20)
  store.append(draw(rng, at, store.live))
}

function hashState(hash: Hash, state: State, rng: Rng): void {
  const accounts = [...state.accounts.values()]
  let balance = 0
  let spent = 0
  for (const account of accounts) {
    balance += account.balanceCents
    spent += account.spentCents
  }
  let budget = 0
  let impressions = 0
  let plays = 0
  let refused = 0
  let pausedSeconds = 0
  for (const campaign of state.campaigns.values()) {
    budget += campaign.budgetCents
    impressions += campaign.impressions
    plays += campaign.plays
    refused += campaign.refused
    pausedSeconds += campaign.pausedSeconds
  }
  const sums = [balance, spent, budget, impressions, plays, refused, pausedSeconds]
  for (const n of [accounts.length, state.campaigns.size, state.ignored, ...sums]) hash.add(n)

  accounts.sort((a, b) => b.spentCents - a.spentCents || a.id - b.id)
  for (const { id, name, spentCents, campaigns } of accounts.slice(0, TOP_ACCOUNTS)) {
    hash.add(id)
    hash.addString(name)
    hash.add(spentCents)
    hash.add(campaigns.length)
  }
  if (state.campaigns.size === 0) return
  for (let n = 0; n < SAMPLES; n++) hashCampaign(hash, state.campaign(1 + rng.below(state.campaigns.size)))
}

function hashCampaign(hash: Hash, c: Campaign): void {
  hash.add(c.id)
  hash.add(c.account)
  hash.addString(c.name)
  for (const n of [c.budgetCents, c.spentCents, c.impressions, c.plays, c.refused]) hash.add(n)
  for (const n of [c.lastPlayAt, c.lastScreen, c.pausedAt ?? 0, c.pausedSeconds]) hash.add(n)
}

const store = new EventStore()
const setupRng = new Rng(1)
appendNext(store, setupRng, openAccount)
appendNext(store, setupRng, createCampaign)
for (let n = 2; n < SETUP_EVENTS; n++) appendNext(store, setupRng, drawEvent)

run((i) => {
  const rng = new Rng(i + 10)
  const hash = new Hash()
  for (let n = 0; n < NEW_EVENTS; n++) appendNext(store, rng, drawEvent)
  for (let n = 0; n < REPLAYS; n++) hashState(hash, store.stateAt(rng.below(store.lastAt + 1)), rng)
  return hash.value
})
