import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'

const SCREENS = 250
const CREATIVES = 2000
const CREATIVES_PER_CAMPAIGN = 10
const ROTATION = 12
const SECONDS = [10, 15, 20, 30]

/** How far a play may be from its booking, in seconds. */
const TOLERANCE = 90
const LATEST = 1800

type Booking = { id: number; screen: string; creative: number; at: number; priceCents: number }
type Proof = { id: number; screen: string; creative: number; at: number; receivedAt: number }

type Day = { bookings: Booking[]; proofs: Proof[] }

type ScreenReport = {
  code: string
  matched: number
  late: number
  billedCents: number
  /** Sum over the matched plays. */
  drift: number
  missing: Booking[]
  extra: Proof[]
}
type CampaignReport = { matched: number; late: number; missing: number; bookedCents: number; billedCents: number }

// --- Matching

function dayOf(days: Map<string, Day>, screen: string): Day {
  let day = days.get(screen)
  if (day === undefined) {
    day = { bookings: [], proofs: [] }
    days.set(screen, day)
  }
  return day
}

function groupByScreen(bookings: Booking[], proofs: Proof[], asOf: number): Map<string, Day> {
  const days = new Map<string, Day>()
  for (const booking of bookings) {
    if (booking.at > asOf) break
    dayOf(days, booking.screen).bookings.push(booking)
  }
  for (const proof of proofs) {
    if (proof.receivedAt > asOf) break
    dayOf(days, proof.screen).proofs.push(proof)
  }
  for (const { proofs } of days.values()) proofs.sort((a, b) => a.at - b.at || a.id - b.id)
  return days
}

/** The proof each booking claims, and which proofs are taken. */
class Claims {
  readonly proofs: (Proof | undefined)[]
  readonly taken: boolean[]
  private readonly day: Day

  constructor(day: Day) {
    this.day = day
    this.proofs = day.bookings.map(() => undefined)
    this.taken = day.proofs.map(() => false)
  }

  /** Every booking still without a proof takes the first free one played `least` to `most` seconds after its time. */
  claim(least: number, most: number): void {
    const { bookings, proofs } = this.day
    let from = 0
    for (const [b, { at, creative }] of bookings.entries()) {
      while (from < proofs.length && proofs[from]!.at < at + least) from++
      if (this.proofs[b] !== undefined) continue
      for (let p = from; p < proofs.length && proofs[p]!.at <= at + most; p++) {
        if (this.taken[p] || proofs[p]!.creative !== creative) continue
        this.taken[p] = true
        this.proofs[b] = proofs[p]
        break
      }
    }
  }
}

function campaignOf(campaigns: Map<number, CampaignReport>, creative: number): CampaignReport {
  const id = Math.floor(creative / CREATIVES_PER_CAMPAIGN)
  let campaign = campaigns.get(id)
  if (campaign === undefined) {
    campaign = { matched: 0, late: 0, missing: 0, bookedCents: 0, billedCents: 0 }
    campaigns.set(id, campaign)
  }
  return campaign
}

function reconcile(code: string, day: Day, campaigns: Map<number, CampaignReport>): ScreenReport {
  const claims = new Claims(day)
  claims.claim(-TOLERANCE, TOLERANCE)
  claims.claim(TOLERANCE + 1, LATEST)

  const extra = day.proofs.filter((_, p) => !claims.taken[p])
  const report: ScreenReport = { code, matched: 0, late: 0, billedCents: 0, drift: 0, missing: [], extra }
  for (const [b, booking] of day.bookings.entries()) {
    const campaign = campaignOf(campaigns, booking.creative)
    campaign.bookedCents += booking.priceCents
    const proof = claims.proofs[b]
    if (proof === undefined) {
      campaign.missing++
      report.missing.push(booking)
      continue
    }
    const drift = proof.at - booking.at
    const isLate = drift > TOLERANCE
    const billed = isLate ? Math.floor(booking.priceCents / 2) : booking.priceCents
    campaign.billedCents += billed
    report.billedCents += billed
    if (isLate) {
      campaign.late++
      report.late++
    } else {
      campaign.matched++
      report.matched++
      report.drift += drift
    }
  }
  return report
}

// --- Setup

type Player = { clockError: number; sendsBatches: boolean; rotation: number[] }

function drawPlayer(rng: Rng): Player {
  const clockError = rng.below(10) === 0 ? rng.below(121) - 60 : 0
  const sendsBatches = rng.below(20) === 0
  return { clockError, sendsBatches, rotation: Array.from({ length: ROTATION }, () => rng.below(CREATIVES)) }
}

/** When a booking for `at` really plays, if it does. */
function drawPlay(rng: Rng, at: number): number | undefined {
  const fate = rng.below(100)
  if (fate < 4) return undefined
  if (fate < 9) return at + TOLERANCE + 1 + rng.below(2700)
  return at + rng.below(61) - 20
}

function simulate(rng: Rng, screen: Screen, bookings: Booking[], proofs: Proof[]): void {
  const { clockError, sendsBatches, rotation } = drawPlayer(rng)
  const prove = (creative: number, playedAt: number) => {
    const receivedAt = playedAt + rng.below(sendsBatches ? 14_400 : 120)
    proofs.push({ id: proofs.length + 1, screen: screen.code, creative, at: playedAt + clockError, receivedAt })
  }
  let at = screen.openHour * 3600 + rng.below(30)
  while (at < screen.closeHour * 3600) {
    const creative = rotation[rng.below(ROTATION)]!
    const seconds = SECONDS[rng.below(SECONDS.length)]!
    bookings.push({ id: bookings.length + 1, screen: screen.code, creative, at, priceCents: 20 + rng.below(180) })
    const playedAt = drawPlay(rng, at)
    if (playedAt !== undefined) {
      prove(creative, playedAt)
      if (rng.below(100) === 0) prove(creative, playedAt)
    }
    if (rng.below(60) === 0) {
      const unbooked = rotation[rng.below(ROTATION)]!
      prove(unbooked, at + rng.below(60))
    }
    at += seconds + rng.below(60)
  }
}

const bookings: Booking[] = []
const proofs: Proof[] = []
const setupRng = new Rng(77)
for (const screen of makePool(SCREENS, 12)) simulate(setupRng, screen, bookings, proofs)
bookings.sort((a, b) => a.at - b.at || a.id - b.id)
proofs.sort((a, b) => a.receivedAt - b.receivedAt || a.id - b.id)

run((i) => {
  const asOf = 36_000 + new Rng(i).below(57_600)
  const days = [...groupByScreen(bookings, proofs, asOf)].sort(([a], [b]) => (a < b ? -1 : 1))
  const campaigns = new Map<number, CampaignReport>()
  const hash = new Hash()
  for (const [code, day] of days) {
    const { matched, late, billedCents, drift, missing, extra } = reconcile(code, day, campaigns)
    hash.addString(code)
    for (const n of [matched, late, missing.length, extra.length, billedCents]) hash.add(n)
    hash.addFloat(matched === 0 ? 0 : drift / matched)
    for (const { id } of missing) hash.add(id)
    for (const { id } of extra) hash.add(id)
  }
  for (const [id, campaign] of [...campaigns].sort(([a], [b]) => a - b)) {
    const { matched, late, missing, bookedCents, billedCents } = campaign
    for (const n of [id, matched, late, missing, bookedCents, billedCents]) hash.add(n)
  }
  return hash.value
})
