export type Export = { network: string; exportedAt: string; screens: Screen[] }

export type Screen = {
  code: string
  name: string
  place: { country: string; city: string; lat: number; lon: number }
  venue: string
  size: { width: number; height: number }
  floorCents: number
  weeklyImpressions: number
  closedUntil: string | null
  tags: string[]
  bookings: Booking[]
}

export type Booking = {
  campaign: string
  advertiser: string
  status: Status
  from: string
  to: string
  share: number
  cpmCents: number
}

const STATUSES = ['draft', 'confirmed', 'live', 'cancelled'] as const
export type Status = (typeof STATUSES)[number]

export function parseExport(text: string): Export {
  const { network, exportedAt, screens } = object(JSON.parse(text))
  return { network: string(network), exportedAt: string(exportedAt), screens: list(screens, decodeScreen) }
}

function decodeScreen(json: unknown): Screen {
  const screen = object(json)
  const { country, city, lat, lon } = object(screen.place)
  const { width, height } = object(screen.size)
  return {
    code: string(screen.code),
    name: string(screen.name),
    place: { country: string(country), city: string(city), lat: number(lat), lon: number(lon) },
    venue: string(screen.venue),
    size: { width: int(width), height: int(height) },
    floorCents: int(screen.floorCents),
    weeklyImpressions: int(screen.weeklyImpressions),
    closedUntil: screen.closedUntil === null ? null : string(screen.closedUntil),
    tags: list(screen.tags, string),
    bookings: list(screen.bookings, decodeBooking),
  }
}

function decodeBooking(json: unknown): Booking {
  const { campaign, advertiser, status, from, to, share, cpmCents } = object(json)
  const known = STATUSES.find((name) => name === status)
  if (known === undefined) throw new TypeError(`unknown status: ${String(status)}`)
  return {
    campaign: string(campaign),
    advertiser: string(advertiser),
    status: known,
    from: string(from),
    to: string(to),
    share: number(share),
    cpmCents: int(cpmCents),
  }
}

function object(json: unknown): Record<string, unknown> {
  if (typeof json !== 'object' || json === null || Array.isArray(json)) throw new TypeError('expected an object')
  return json as Record<string, unknown>
}

function list<T>(json: unknown, decode: (item: unknown) => T): T[] {
  if (!Array.isArray(json)) throw new TypeError('expected an array')
  return json.map((item) => decode(item))
}

function string(json: unknown): string {
  if (typeof json !== 'string') throw new TypeError('expected a string')
  return json
}

function number(json: unknown): number {
  if (typeof json !== 'number') throw new TypeError('expected a number')
  return json
}

function int(json: unknown): number {
  if (!Number.isSafeInteger(json)) throw new TypeError('expected an integer')
  return json as number
}
