import { type Hash, Rng } from './bench.ts'
import { cos, sin } from './math.ts'

/** One digital screen in the fake inventory pool. */
export type Screen = {
  id: number
  code: string
  name: string
  country: string
  city: string
  lat: number
  lon: number
  venue: string
  width: number
  height: number
  floorCents: number
  weeklyImpressions: number
  openHour: number
  /** Exclusive; at most 24. */
  closeHour: number
  /** Bit c is set if advertiser category c may not run here. */
  blockedCategories: number
  tags: string[]
}

export const CATEGORY_COUNT = 24
export const CITY_COUNT = 120
export const COUNTRIES = ['AT', 'BE', 'DK', 'EE', 'ES', 'FI', 'FR', 'GB', 'IE', 'NL', 'NO', 'SE']
export const VENUES = ['airport', 'bus_shelter', 'cafe', 'cinema', 'gym', 'mall', 'metro', 'office', 'petrol', 'pub', 'rail', 'retail', 'stadium', 'street', 'supermarket', 'university']
export const TAGS = ['24h', 'accessible', 'atrium', 'audio', 'bright', 'canopy', 'central', 'corner', 'curved', 'dimmed', 'double', 'eyelevel', 'food', 'footfall', 'heritage', 'highway', 'indoor', 'landmark', 'leisure', 'night', 'outdoor', 'park', 'premium', 'queue', 'riverside', 'roadside', 'school', 'seaside', 'station', 'tourist', 'transit', 'weekend']
const SIZES = [
  [1080, 1920],
  [1920, 1080],
  [768, 1366],
  [1280, 720],
  [2160, 3840],
] as const
const SYLLABLES = ['bar', 'cor', 'dun', 'el', 'fen', 'gar', 'hol', 'ing', 'jor', 'kir', 'lun', 'mar', 'nor', 'os', 'pel', 'quin', 'ros', 'sund', 'tor', 'ul', 'ver', 'wick', 'yar', 'zel']
const STREETS = ['Harbour', 'Station', 'Market', 'Church', 'Mill', 'Castle', 'Bridge', 'Garden', 'King', 'Queen', 'North', 'South']

type City = { name: string; country: string; lat: number; lon: number }

function makeCities(): City[] {
  const rng = new Rng(7)
  return Array.from({ length: CITY_COUNT }, (_, i) => {
    const name = SYLLABLES[rng.below(24)]! + SYLLABLES[rng.below(24)]! + SYLLABLES[rng.below(24)]!
    return {
      name: `${name[0]!.toUpperCase()}${name.slice(1)}-${i}`,
      country: COUNTRIES[i % COUNTRIES.length]!,
      lat: 37 + rng.float() * 28,
      lon: -9 + rng.float() * 38,
    }
  })
}

/** The same `count` and `seed` give the same pool in every language. */
export function makePool(count: number, seed: number): Screen[] {
  const cities = makeCities()
  const rng = new Rng(seed)
  return Array.from({ length: count }, (_, i) => {
    // Squaring skews screens towards the first cities.
    const u = rng.float()
    const city = cities[Math.floor(u * u * CITY_COUNT)]!
    const angle = rng.float() * 6.283185307179586
    const distance = rng.float() * 0.15
    const [width, height] = SIZES[rng.below(5)]!
    const openHour = rng.below(4) === 0 ? 0 : 5 + rng.below(4)
    return {
      id: i + 1,
      code: `SCR-${String(i + 1).padStart(6, '0')}`,
      name: `${STREETS[rng.below(12)]!} Street ${1 + rng.below(300)}`,
      country: city.country,
      city: city.name,
      lat: city.lat + distance * sin(angle),
      lon: city.lon + distance * cos(angle),
      venue: VENUES[rng.below(16)]!,
      width,
      height,
      floorCents: 50 + rng.below(1950),
      weeklyImpressions: 500 + rng.below(1000) * rng.below(400),
      openHour,
      closeHour: openHour === 0 ? 24 : 20 + rng.below(5),
      blockedCategories: (rng.next() & rng.next() & rng.next() & 0xffffff) >>> 0,
      tags: makeTags(rng),
    }
  })
}

function makeTags(rng: Rng): string[] {
  const start = rng.below(32)
  const count = rng.below(5)
  return Array.from({ length: count }, (_, k) => TAGS[(start + k * 7) % 32]!)
}

/** Expected impressions for each hour of the week, Monday 00:00 first; 0 while the screen is off. */
export function hourlyImpressions(screen: Screen): Int32Array {
  const rng = new Rng(screen.id)
  const hours = new Int32Array(168)
  for (let h = 0; h < 168; h++) {
    const hour = h % 24
    if (hour < screen.openHour || hour >= screen.closeHour) continue
    const commute = hour === 8 || hour === 17 ? 3 : 1
    const weekend = h >= 120 ? 2 : 3
    hours[h] = Math.floor((screen.weeklyImpressions * commute * weekend * (50 + rng.below(100))) / 50_000)
  }
  return hours
}

export function hashScreen(hash: Hash, s: Screen): void {
  hash.add(s.id)
  for (const text of [s.code, s.name, s.country, s.city, s.venue, ...s.tags]) hash.addString(text)
  hash.addFloat(s.lat)
  hash.addFloat(s.lon)
  for (const n of [s.width, s.height, s.floorCents, s.weeklyImpressions, s.openHour, s.closeHour, s.blockedCategories]) hash.add(n)
}
