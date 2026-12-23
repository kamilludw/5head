import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { CATEGORY_COUNT, COUNTRIES, type Screen, VENUES, makePool } from '../../lib/ts/pool.ts'

const SLOTS_PER_HOUR = 360
const FLIGHT_DAYS = 28
/** Percent of an hour that may be sold; the rest is for house content. */
const MAX_SOLD = 95
/** Limits what a campaign held back by separation rules can catch up on. */
const MAX_CREDIT = 300
/** Slots between two plays of one category. */
const CATEGORY_GAP = 4
const HOUSE = 0
const HOUSE_CREATIVES = 8

const ALL_WEEK = 0b1111111
const WEEKDAYS = 0b0011111
const WEEKEND = 0b1100000
const DAYPARTS = [hours(0, 24), hours(6, 10), hours(11, 14), hours(16, 20), hours(7, 10) | hours(16, 19), hours(20, 24)]

type Campaign = {
  id: number
  category: number
  countries: string[]
  avoidedVenue: string
  firstDay: number
  lastDay: number
  /** Bit 0 is Monday. */
  weekdays: number
  /** Bit h is the hour from h:00. */
  hours: number
  share: number
  spotSlots: number
  gap: number
  creatives: number
}

type Booking = {
  campaign: Campaign
  credit: number
  /** First slot at which it may play again. */
  readyAt: number
  plays: number
}

type Play = { slot: number; campaign: number; creative: number }

/** Bits for the hours from `from` until `to`. */
function hours(from: number, to: number): number {
  return ((1 << (to - from)) - 1) << from
}

function drawCampaign(rng: Rng, id: number): Campaign {
  const category = rng.below(CATEGORY_COUNT)
  const countries = Array.from({ length: 3 }, () => COUNTRIES[rng.below(12)]!)
  const avoidedVenue = VENUES[rng.below(16)]!
  const firstDay = rng.below(FLIGHT_DAYS)
  return {
    id,
    category,
    countries,
    avoidedVenue,
    firstDay,
    lastDay: firstDay + 6 + rng.below(FLIGHT_DAYS),
    weekdays: [ALL_WEEK, ALL_WEEK, WEEKDAYS, WEEKEND][rng.below(4)]!,
    hours: DAYPARTS[rng.below(DAYPARTS.length)]!,
    share: 4 + rng.below(14),
    spotSlots: 1 + rng.below(3),
    gap: 2 + rng.below(8),
    creatives: 1 + rng.below(4),
  }
}

function mayRun(c: Campaign, screen: Screen, day: number): boolean {
  return (
    c.countries.includes(screen.country) &&
    c.avoidedVenue !== screen.venue &&
    ((screen.blockedCategories >>> c.category) & 1) === 0 &&
    c.firstDay <= day &&
    day <= c.lastDay &&
    ((c.weekdays >>> (day % 7)) & 1) === 1
  )
}

function book(campaigns: Campaign[], screen: Screen, day: number): Booking[] {
  const open = hours(screen.openHour, screen.closeHour)
  const sold = new Int32Array(24)
  const bookings: Booking[] = []
  for (const campaign of campaigns) {
    const active = campaign.hours & open
    if (active === 0 || !mayRun(campaign, screen, day)) continue
    if (sold.some((share, hour) => ((active >>> hour) & 1) === 1 && share + campaign.share > MAX_SOLD)) continue
    for (let hour = 0; hour < 24; hour++) {
      if (((active >>> hour) & 1) === 1) sold[hour]! += campaign.share
    }
    bookings.push({ campaign, credit: 0, readyAt: 0, plays: 0 })
  }
  return bookings
}

function nextDue(active: Booking[], slot: number, end: number, categoryReadyAt: Int32Array): Booking | undefined {
  let best: Booking | undefined
  for (const b of active) {
    if (b.credit < 0 || (best !== undefined && b.credit <= best.credit)) continue
    if (slot + b.campaign.spotSlots > end || slot < b.readyAt || slot < categoryReadyAt[b.campaign.category]!) continue
    best = b
  }
  return best
}

function buildPlaylist(screen: Screen, bookings: Booking[]): Play[] {
  const playlist: Play[] = []
  const categoryReadyAt = new Int32Array(CATEGORY_COUNT)
  let housePlays = 0
  for (let hour = screen.openHour; hour < screen.closeHour; hour++) {
    const active = bookings.filter((b) => ((b.campaign.hours >>> hour) & 1) === 1)
    const end = (hour + 1) * SLOTS_PER_HOUR
    let slot = hour * SLOTS_PER_HOUR
    while (slot < end) {
      const due = nextDue(active, slot, end, categoryReadyAt)
      const length = due?.campaign.spotSlots ?? 1
      for (const b of active) b.credit = Math.min(b.credit + b.campaign.share * length, MAX_CREDIT)
      if (due === undefined) {
        playlist.push({ slot, campaign: HOUSE, creative: housePlays % HOUSE_CREATIVES })
        housePlays++
      } else {
        playlist.push({ slot, campaign: due.campaign.id, creative: due.plays % due.campaign.creatives })
        due.plays++
        due.credit -= 100 * length
        due.readyAt = slot + length + due.campaign.gap
        categoryReadyAt[due.campaign.category] = slot + length + CATEGORY_GAP
      }
      slot += length
    }
  }
  return playlist
}

function countOpenHours(c: Campaign, screen: Screen): number {
  let count = 0
  for (let hour = screen.openHour; hour < screen.closeHour; hour++) count += (c.hours >>> hour) & 1
  return count
}

const pool = makePool(3_000, 2)
const campaignRng = new Rng(11)
const campaigns = Array.from({ length: 400 }, (_, i) => drawCampaign(campaignRng, i + 1))

run((i) => {
  const hash = new Hash()
  const rng = new Rng(i)
  const day = 14 + rng.below(14)
  const soldHundredths = new Array<number>(campaigns.length + 1).fill(0)
  const playedSlots = new Array<number>(campaigns.length + 1).fill(0)
  for (let n = 0; n < 150; n++) {
    const screen = pool[rng.below(pool.length)]!
    const bookings = book(campaigns, screen, day)
    for (const play of buildPlaylist(screen, bookings)) {
      hash.add(play.slot)
      hash.add(play.campaign)
      hash.add(play.creative)
    }
    for (const { campaign, plays } of bookings) {
      soldHundredths[campaign.id]! += campaign.share * countOpenHours(campaign, screen) * SLOTS_PER_HOUR
      playedSlots[campaign.id]! += plays * campaign.spotSlots
    }
  }
  for (const { id } of campaigns) {
    hash.add(soldHundredths[id]!)
    hash.add(playedSlots[id]!)
  }
  return hash.value
})
