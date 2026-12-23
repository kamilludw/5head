import type { Catalogue, Daypart, Network, Panel, Photo, Site } from './catalogue.ts'

export type Query = { minWeekly: number; excludedVenue: string; budget: number; markupPct: number }

type Totals = { panels: number; weekly: number }

type Report = Totals & {
  owner: string
  generatedAt: number
  countries: (Totals & { country: string; cities: CityGroup[] })[]
  networks: NetworkSummary[]
}

type CityGroup = Totals & { city: string; venues: VenueGroup[] }
type VenueGroup = Totals & { venue: string; lowestCpm?: number; highestCpm?: number; items: Item[] }

type Item = {
  id: string
  title?: string
  network: number
  site: string
  street: string
  zip?: string
  lat: number
  lon: number
  width: number
  height: number
  orientation: 'portrait' | 'landscape'
  audio: boolean
  since?: string
  openHours: number
  weekly: number
  blockedMask: number
  cpm: Partial<Record<Daypart, number>>
  tags?: string[]
  photo?: string
  notes?: string
}

type NetworkSummary = Totals & { id: number; name: string; email: string; phone?: string; sites: number }

export function makeReport({ owner, generatedAt, networks }: Catalogue, query: Query): Report {
  const byCountry = new Map<string, Map<string, Map<string, Item[]>>>()
  const summaries: NetworkSummary[] = []
  for (const network of networks) {
    const summary = summarise(network)
    summaries.push(summary)
    for (const site of network.sites) {
      if (site.venue === query.excludedVenue) continue
      for (const panel of site.panels) {
        if (panel.weekly < query.minWeekly) continue
        summary.panels++
        summary.weekly += panel.weekly
        const { country, city } = site.address
        const byCity = getOrInsert(byCountry, country, () => new Map<string, Map<string, Item[]>>())
        const byVenue = getOrInsert(byCity, city, () => new Map<string, Item[]>())
        getOrInsert(byVenue, site.venue, () => []).push(toItem(network, site, panel, query))
      }
    }
  }
  summaries.sort((a, b) => b.weekly - a.weekly || a.id - b.id)
  const countries = sortedEntries(byCountry).map(([country, byCity]) => {
    const cities = sortedEntries(byCity).map(([city, byVenue]) => {
      const venues = sortedEntries(byVenue).map(([venue, items]) => toVenueGroup(venue, items))
      return { city, ...add(venues), venues }
    })
    return { country, ...add(cities), cities }
  })
  return { owner, generatedAt, ...add(countries), countries, networks: summaries }
}

function summarise({ id, name, contact, sites }: Network): NetworkSummary {
  return { id, name, email: contact.email, phone: contact.phone ?? undefined, sites: sites.length, panels: 0, weekly: 0 }
}

function toItem(network: Network, site: Site, panel: Panel, query: Query): Item {
  const [lat, lon] = site.position
  const [width, height] = panel.size
  const cpm: Item['cpm'] = {}
  for (const rate of panel.rates) {
    if ((rate.minSpend ?? 0) > query.budget) continue
    cpm[rate.daypart] = Math.floor((rate.cpm * (100 + query.markupPct)) / 100)
  }
  return {
    id: panel.code,
    title: panel.label ?? undefined,
    network: network.id,
    site: site.ref,
    street: site.address.street,
    zip: site.address.zip ?? undefined,
    lat,
    lon,
    width,
    height,
    orientation: height > width ? 'portrait' : 'landscape',
    audio: panel.audio,
    since: panel.installed ?? undefined,
    openHours: panel.hours.reduce((sum, [open, close]) => sum + close - open, 0),
    weekly: panel.weekly,
    blockedMask: panel.blocked.reduce((mask, category) => mask | (1 << category), 0),
    cpm,
    tags: panel.tags.length > 0 ? panel.tags : undefined,
    photo: largest(panel.photos ?? [])?.url,
    notes: site.notes ?? undefined,
  }
}

function largest(photos: Photo[]): Photo | undefined {
  let best: Photo | undefined
  for (const photo of photos) {
    if (best === undefined || photo.width * photo.height > best.width * best.height) best = photo
  }
  return best
}

function toVenueGroup(venue: string, items: Item[]): VenueGroup {
  items.sort((a, b) => b.weekly - a.weekly || (a.id < b.id ? -1 : 1))
  let lowestCpm: number | undefined
  let highestCpm: number | undefined
  let weekly = 0
  for (const item of items) {
    weekly += item.weekly
    for (const cpm of Object.values(item.cpm)) {
      lowestCpm = Math.min(lowestCpm ?? cpm, cpm)
      highestCpm = Math.max(highestCpm ?? cpm, cpm)
    }
  }
  return { venue, panels: items.length, weekly, lowestCpm, highestCpm, items }
}

function add(groups: Totals[]): Totals {
  const total = { panels: 0, weekly: 0 }
  for (const { panels, weekly } of groups) {
    total.panels += panels
    total.weekly += weekly
  }
  return total
}

function getOrInsert<K, V>(map: Map<K, V>, key: K, make: () => V): V {
  let value = map.get(key)
  if (value === undefined) {
    value = make()
    map.set(key, value)
  }
  return value
}

function sortedEntries<V>(map: Map<string, V>): [string, V][] {
  return [...map].sort(([a], [b]) => (a < b ? -1 : 1))
}
