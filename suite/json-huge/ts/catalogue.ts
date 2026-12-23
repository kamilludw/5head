export type Catalogue = { owner: string; generatedAt: number; networks: Network[] }

export type Network = {
  id: number
  name: string
  contact: { email: string; phone: string | null }
  sites: Site[]
}

export type Site = {
  ref: string
  address: { street: string; zip: string | null; city: string; country: string }
  venue: string
  /** Latitude and longitude in millionths of a degree. */
  position: Pair
  notes: string | null
  panels: Panel[]
}

export type Panel = {
  code: string
  label: string | null
  size: Pair
  audio: boolean
  installed: string | null
  /** Opening and closing hour, Monday first. */
  hours: Pair[]
  rates: Rate[]
  weekly: number
  blocked: number[]
  tags: string[]
  photos?: Photo[]
}

export type Rate = { daypart: Daypart; cpm: number; minSpend: number | null }
export type Photo = { url: string; width: number; height: number }
export type Pair = [number, number]

export const DAYPARTS = ['morning', 'day', 'evening', 'night'] as const
export type Daypart = (typeof DAYPARTS)[number]

export function parseCatalogue(text: string): Catalogue {
  const { owner, generatedAt, networks } = object(JSON.parse(text))
  return { owner: string(owner), generatedAt: int(generatedAt), networks: list(networks, decodeNetwork) }
}

function decodeNetwork(json: unknown): Network {
  const { id, name, contact, sites } = object(json)
  const { email, phone } = object(contact)
  return {
    id: int(id),
    name: string(name),
    contact: { email: string(email), phone: nullable(phone, string) },
    sites: list(sites, decodeSite),
  }
}

function decodeSite(json: unknown): Site {
  const site = object(json)
  const { street, zip, city, country } = object(site.address)
  return {
    ref: string(site.ref),
    address: { street: string(street), zip: nullable(zip, string), city: string(city), country: string(country) },
    venue: string(site.venue),
    position: pair(site.position),
    notes: nullable(site.notes, string),
    panels: list(site.panels, decodePanel),
  }
}

function decodePanel(json: unknown): Panel {
  const panel = object(json)
  return {
    code: string(panel.code),
    label: nullable(panel.label, string),
    size: pair(panel.size),
    audio: boolean(panel.audio),
    installed: nullable(panel.installed, string),
    hours: list(panel.hours, pair),
    rates: list(panel.rates, decodeRate),
    weekly: int(panel.weekly),
    blocked: list(panel.blocked, int),
    tags: list(panel.tags, string),
    photos: panel.photos === undefined ? undefined : list(panel.photos, decodePhoto),
  }
}

function decodeRate(json: unknown): Rate {
  const { daypart, cpm, minSpend } = object(json)
  const known = DAYPARTS.find((name) => name === daypart)
  if (known === undefined) throw new TypeError(`unknown daypart: ${String(daypart)}`)
  return { daypart: known, cpm: int(cpm), minSpend: nullable(minSpend, int) }
}

function decodePhoto(json: unknown): Photo {
  const { url, width, height } = object(json)
  return { url: string(url), width: int(width), height: int(height) }
}

function object(json: unknown): Record<string, unknown> {
  if (typeof json !== 'object' || json === null || Array.isArray(json)) throw new TypeError('expected an object')
  return json as Record<string, unknown>
}

function list<T>(json: unknown, decode: (item: unknown) => T): T[] {
  if (!Array.isArray(json)) throw new TypeError('expected an array')
  return json.map((item) => decode(item))
}

function pair(json: unknown): Pair {
  if (!Array.isArray(json) || json.length !== 2) throw new TypeError('expected two numbers')
  return [int(json[0]), int(json[1])]
}

function string(json: unknown): string {
  if (typeof json !== 'string') throw new TypeError('expected a string')
  return json
}

function boolean(json: unknown): boolean {
  if (typeof json !== 'boolean') throw new TypeError('expected a boolean')
  return json
}

function int(json: unknown): number {
  if (!Number.isSafeInteger(json)) throw new TypeError('expected an integer')
  return json as number
}

function nullable<T>(json: unknown, decode: (json: unknown) => T): T | null {
  return json === null || json === undefined ? null : decode(json)
}
