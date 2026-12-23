import { readFileSync } from 'node:fs'
import { type Booking, type Export, type Screen, type Status, parseExport } from './export.ts'

const PERIOD = { from: '2026-11-01', to: '2026-11-30' }
const BOX = { south: 45, north: 62, west: -5, east: 25 }
const STATUSES: Status[] = ['confirmed', 'live']
const MIN_WEEKLY = 5000
const MAX_GROUPS = 40
const TOP_SCREENS = 3

type ScreenResult = { code: string; name: string; city: string; size: string; bookings: number; revenueCents: number }
type Group = {
  country: string
  venue: string
  bookings: number
  impressions: number
  revenueCents: number
  campaigns: Set<string>
  advertisers: Set<string>
  screens: ScreenResult[]
}

function isWanted({ place, tags, weeklyImpressions, closedUntil }: Screen): boolean {
  return (
    place.lat >= BOX.south && place.lat <= BOX.north && place.lon >= BOX.west && place.lon <= BOX.east &&
    !tags.includes('dimmed') &&
    weeklyImpressions >= MIN_WEEKLY &&
    (closedUntil === null || closedUntil < PERIOD.from)
  )
}

function counts(booking: Booking, screen: Screen): boolean {
  return (
    STATUSES.includes(booking.status) &&
    booking.from <= PERIOD.to && booking.to >= PERIOD.from &&
    booking.cpmCents >= screen.floorCents
  )
}

function groupScreens(screens: Screen[]): Group[] {
  const groups = new Map<string, Group>()
  for (const screen of screens) {
    if (!isWanted(screen)) continue
    const bookings = screen.bookings.filter((booking) => counts(booking, screen))
    if (bookings.length === 0) continue

    const { venue, place, size } = screen
    const key = `${place.country}/${venue}`
    let group = groups.get(key)
    if (group === undefined) {
      group = { country: place.country, venue, bookings: 0, impressions: 0, revenueCents: 0, campaigns: new Set(), advertisers: new Set(), screens: [] }
      groups.set(key, group)
    }
    const result: ScreenResult = {
      code: screen.code,
      name: screen.name,
      city: place.city,
      size: `${size.width}x${size.height}`,
      bookings: bookings.length,
      revenueCents: 0,
    }
    for (const { share, cpmCents, campaign, advertiser } of bookings) {
      const impressions = Math.floor(screen.weeklyImpressions * share)
      group.impressions += impressions
      result.revenueCents += Math.floor((impressions * cpmCents) / 1000)
      group.campaigns.add(campaign)
      group.advertisers.add(advertiser)
    }
    group.bookings += result.bookings
    group.revenueCents += result.revenueCents
    group.screens.push(result)
  }
  return [...groups.values()]
}

function compareNames(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

function sum<T>(items: T[], value: (item: T) => number): number {
  return items.reduce((total, item) => total + value(item), 0)
}

function makeReport({ network, exportedAt, screens }: Export) {
  const groups = groupScreens(screens)
  groups.sort((a, b) => b.revenueCents - a.revenueCents || compareNames(a.country, b.country) || compareNames(a.venue, b.venue))
  return {
    network,
    exportedAt,
    period: PERIOD,
    screens: sum(groups, (group) => group.screens.length),
    bookings: sum(groups, (group) => group.bookings),
    revenueCents: sum(groups, (group) => group.revenueCents),
    groups: groups.slice(0, MAX_GROUPS).map((group) => ({
      country: group.country,
      venue: group.venue,
      screens: group.screens.length,
      bookings: group.bookings,
      impressions: group.impressions,
      revenueCents: group.revenueCents,
      campaigns: group.campaigns.size,
      advertisers: [...group.advertisers].sort(),
      top: group.screens.sort((a, b) => b.revenueCents - a.revenueCents || compareNames(a.code, b.code)).slice(0, TOP_SCREENS),
    })),
  }
}

const path = process.argv[2]
if (path === undefined) throw new Error('usage: cli-query <file>')
console.log(JSON.stringify(makeReport(parseExport(readFileSync(path, 'utf8'))), null, 2))
