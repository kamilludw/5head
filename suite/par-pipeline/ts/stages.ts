import { Rng } from '../../lib/ts/bench.ts'
import { type Screen, hourlyImpressions } from '../../lib/ts/pool.ts'
import { BLOCK_LINES, CAMPAIGNS, campaignName, formatSignature, makeScreens, sign } from './log.ts'

const ADVERTISERS = ['Burger Barn', 'City Theatre', 'Fjord Water', 'Lumen Energy', 'Nordic Air', 'Oak Bank', 'Pixel Phones', 'Swift Parcels', 'Tiger Cola', 'Vela Optics']
const DAYPARTS = ['night', 'morning', 'day', 'evening']

type Rejects = { unreadable: number; forged: number; unknown: number }
export type Batch<T> = { plays: T[]; rejects: Rejects }

export type Play = {
  id: number
  time: number
  screen: string
  campaign: string
  shownMs: number
  isOk: boolean
  signature: string
}

export type EnrichedPlay = {
  id: number
  time: number
  screen: string
  campaign: string
  advertiser: string
  country: string
  venue: string
  daypart: string
  isQualified: boolean
  impressions: number
  revenueCents: number
}

type Campaign = { advertiser: string; cpmCents: number; minShownMs: number }
type PlaceTotals = { plays: number; qualified: number; impressions: number; revenueCents: number }
type CampaignTotals = {
  advertiser: string
  plays: number
  revenueCents: number
  screens: Set<string>
  last: { time: number; id: number; screen: string }
}
type Totals = { rejects: Rejects; places: Map<string, PlaceTotals>; campaigns: Map<string, CampaignTotals> }

/** What the aggregator answers: the totals, with the number of screens in place of the set. */
export type Report = Omit<Totals, 'campaigns'> & { campaigns: Map<string, Omit<CampaignTotals, 'screens'> & { screens: number }> }

export function parseBlock(text: string, block: number): Batch<Play> {
  const batch: Batch<Play> = { plays: [], rejects: { unreadable: 0, forged: 0, unknown: 0 } }
  for (const [n, line] of text.split('\n').entries()) {
    const play = parsePlay(line, block * BLOCK_LINES + n)
    if (play === undefined) batch.rejects.unreadable++
    else batch.plays.push(play)
  }
  return batch
}

function parsePlay(line: string, id: number): Play | undefined {
  const fields = line.split('|')
  if (fields.length !== 6) return undefined
  const [timeText, screen, campaign, shownText, status, signature] = fields as [string, string, string, string, string, string]
  const time = parseWhole(timeText)
  const shownMs = parseWhole(shownText)
  if (time === undefined || shownMs === undefined || (status !== 'ok' && status !== 'failed') || signature.length !== 8) return undefined
  return { id, time, screen, campaign, shownMs, isOk: status === 'ok', signature }
}

function parseWhole(text: string): number | undefined {
  if (text === '') return undefined
  let value = 0
  for (let i = 0; i < text.length; i++) {
    const digit = text.charCodeAt(i) - 48
    if (digit < 0 || digit > 9) return undefined
    value = value * 10 + digit
  }
  return value
}

/** The tables that plays are looked up in. */
export class Tables {
  private readonly screens = new Map<string, { screen: Screen; hourly: Int32Array }>()
  private readonly campaigns = new Map<string, Campaign>()

  constructor() {
    for (const screen of makeScreens()) this.screens.set(screen.code, { screen, hourly: hourlyImpressions(screen) })
    const rng = new Rng(2)
    for (let n = 0; n < CAMPAIGNS; n++) {
      this.campaigns.set(campaignName(n), {
        advertiser: ADVERTISERS[rng.below(ADVERTISERS.length)]!,
        cpmCents: 200 + rng.below(1800),
        minShownMs: 2000 + rng.below(6000),
      })
    }
  }

  enrich({ plays, rejects }: Batch<Play>): Batch<EnrichedPlay> {
    const enriched: Batch<EnrichedPlay> = { plays: [], rejects: { ...rejects } }
    for (const { id, time, screen, campaign, shownMs, isOk, signature } of plays) {
      if (formatSignature(sign(screen, campaign, time, shownMs)) !== signature) {
        enriched.rejects.forged++
        continue
      }
      const at = this.screens.get(screen)
      const terms = this.campaigns.get(campaign)
      if (at === undefined || terms === undefined) {
        enriched.rejects.unknown++
        continue
      }
      // 1970 began on a Thursday; the week of the table begins on Monday.
      const hour = (Math.floor(time / 3600) + 72) % 168
      const impressions = Math.floor((at.hourly[hour]! * shownMs) / 60_000)
      const isQualified = isOk && shownMs >= terms.minShownMs
      enriched.plays.push({
        id,
        time,
        screen,
        campaign,
        advertiser: terms.advertiser,
        country: at.screen.country,
        venue: at.screen.venue,
        daypart: DAYPARTS[Math.floor((hour % 24) / 6)]!,
        isQualified,
        impressions,
        revenueCents: isQualified ? Math.floor((impressions * terms.cpmCents) / 1000) : 0,
      })
    }
    return enriched
  }
}

export function makeTotals(): Totals {
  return { rejects: { unreadable: 0, forged: 0, unknown: 0 }, places: new Map(), campaigns: new Map() }
}

export function addBatch(totals: Totals, { plays, rejects }: Batch<EnrichedPlay>): void {
  totals.rejects.unreadable += rejects.unreadable
  totals.rejects.forged += rejects.forged
  totals.rejects.unknown += rejects.unknown
  for (const play of plays) {
    const key = `${play.country}/${play.venue}/${play.daypart}`
    let place = totals.places.get(key)
    if (place === undefined) {
      place = { plays: 0, qualified: 0, impressions: 0, revenueCents: 0 }
      totals.places.set(key, place)
    }
    place.plays++
    if (play.isQualified) place.qualified++
    place.impressions += play.impressions
    place.revenueCents += play.revenueCents

    const { id, time, screen } = play
    let campaign = totals.campaigns.get(play.campaign)
    if (campaign === undefined) {
      campaign = { advertiser: play.advertiser, plays: 0, revenueCents: 0, screens: new Set(), last: { time, id, screen } }
      totals.campaigns.set(play.campaign, campaign)
    }
    campaign.plays++
    campaign.revenueCents += play.revenueCents
    campaign.screens.add(screen)
    const { last } = campaign
    if (time > last.time || (time === last.time && id > last.id)) campaign.last = { time, id, screen }
  }
}

export function makeReport({ rejects, places, campaigns }: Totals): Report {
  return { rejects, places, campaigns: new Map(Array.from(campaigns, ([name, totals]) => [name, { ...totals, screens: totals.screens.size }])) }
}
