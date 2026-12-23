import { type BidRequest, type Deal, type Imp, parseRequest } from './request.ts'

type Auction = 'first_price' | 'second_price' | 'fixed'

/** The outgoing dialect. */
type PartnerRequest = {
  requestId: string
  receivedAt: number
  respondBy: number
  auction: Auction
  currency: 'EUR'
  test: boolean
  screen: {
    code: string
    name?: string
    publisher?: string
    venue: string
    country?: string
    city?: string
    lat?: number
    lon?: number
  } & Partial<Size>
  spots: Spot[]
  blocked: { categories: string[]; advertisers: string[] }
  sellers: string[]
  totals: { spots: number; impressionsMilli: number; minSpendMicros: number }
}

type Size = { resolution: string; orientation: 'portrait' | 'landscape' }

type Spot = {
  spot: string
  media: 'video' | 'image'
  mimes: string[]
  seconds: [number, number]
  floorMicros: number
  impressionsMilli: number
  playAt: number
  open: boolean
  deals: { deal: string; floorMicros: number; pricing: Auction; seats: string[] }[]
}

type Reason =
  | 'malformed'
  | 'missing_id'
  | 'missing_screen'
  | 'timeout_too_short'
  | 'unsupported_auction'
  | 'unsupported_currency'
  | 'unknown_venue'
  | 'no_usable_spot'

type Rejection = { requestId?: string; rejected: Reason }

const AUCTIONS = new Map<number, Auction>([
  [1, 'first_price'],
  [2, 'second_price'],
  [3, 'fixed'],
])

const EUR_RATES = new Map([
  ['EUR', 1_000_000],
  ['GBP', 1_172_000],
  ['DKK', 134_000],
  ['NOK', 85_300],
  ['SEK', 88_100],
])

const VENUES = new Map([
  ['transit.airports', 'airport'],
  ['transit.buses.shelter', 'bus_shelter'],
  ['transit.subway', 'metro'],
  ['transit.train_stations', 'rail'],
  ['retail.gas_stations', 'petrol'],
  ['retail.grocery', 'supermarket'],
  ['retail.malls', 'mall'],
  ['retail.convenience', 'retail'],
  ['outdoor.urban_panels', 'street'],
  ['health.gyms', 'gym'],
  ['education.colleges', 'university'],
  ['office.lobbies', 'office'],
  ['leisure.bars', 'pub'],
  ['leisure.cafes', 'cafe'],
  ['leisure.cinemas', 'cinema'],
  ['leisure.stadiums', 'stadium'],
])

const COUNTRIES = new Map([
  ['AUT', 'AT'],
  ['BEL', 'BE'],
  ['DNK', 'DK'],
  ['EST', 'EE'],
  ['ESP', 'ES'],
  ['FIN', 'FI'],
  ['FRA', 'FR'],
  ['GBR', 'GB'],
  ['IRL', 'IE'],
  ['NLD', 'NL'],
  ['NOR', 'NO'],
  ['SWE', 'SE'],
])

const CATEGORIES = new Map([
  ['IAB7', 'health'],
  ['IAB8', 'alcohol'],
  ['IAB9', 'gambling'],
  ['IAB11', 'politics'],
  ['IAB14', 'dating'],
  ['IAB23', 'religion'],
  ['IAB25', 'adult'],
])

const MIN_TIMEOUT_MS = 80
const NETWORK_MARGIN_MS = 20
const DEFAULT_FLOOR_MICROS = 500_000

export function translate(text: string, receivedAt: number): PartnerRequest | Rejection {
  let request: BidRequest
  try {
    request = parseRequest(text)
  } catch {
    return { rejected: 'malformed' }
  }
  const { id: requestId, dooh, device, tmax = 300 } = request
  if (requestId === undefined) return { rejected: 'missing_id' }
  if (dooh?.id === undefined) return { requestId, rejected: 'missing_screen' }
  if (tmax < MIN_TIMEOUT_MS) return { requestId, rejected: 'timeout_too_short' }
  const auction = AUCTIONS.get(request.at ?? 2)
  if (auction === undefined) return { requestId, rejected: 'unsupported_auction' }
  const currency = request.cur?.[0] ?? 'EUR'
  if (!EUR_RATES.has(currency)) return { requestId, rejected: 'unsupported_currency' }
  const venue = firstKnown(dooh.venuetype ?? [], VENUES)
  if (venue === undefined) return { requestId, rejected: 'unknown_venue' }

  const spots: Spot[] = []
  let size = sizeOf(device)
  for (const imp of request.imp ?? []) {
    const spot = toSpot(imp, auction, currency, receivedAt)
    if (spot === undefined) continue
    spots.push(spot)
    size ??= sizeOf(imp.video ?? imp.banner)
  }
  if (spots.length === 0) return { requestId, rejected: 'no_usable_spot' }

  const { lat, lon, country, city } = device?.geo ?? {}
  return {
    requestId,
    receivedAt,
    respondBy: receivedAt + tmax - NETWORK_MARGIN_MS,
    auction,
    currency: 'EUR',
    test: request.test === 1,
    screen: {
      code: dooh.id,
      name: dooh.name,
      publisher: dooh.publisher?.id,
      venue,
      country: country === undefined ? undefined : COUNTRIES.get(country),
      city,
      lat,
      lon,
      ...size,
    },
    spots,
    blocked: { categories: blockedCategories(request.bcat ?? []), advertisers: request.badv ?? [] },
    sellers: (request.source?.schain?.nodes ?? []).map(({ asi, sid }) => `${asi}/${sid}`),
    totals: {
      spots: spots.length,
      impressionsMilli: spots.reduce((sum, spot) => sum + spot.impressionsMilli, 0),
      minSpendMicros: spots.reduce((sum, spot) => sum + scale(spot.floorMicros, spot.impressionsMilli), 0),
    },
  }
}

function sizeOf({ w, h }: { w?: number; h?: number } = {}): Size | undefined {
  if (w === undefined || h === undefined) return undefined
  return { resolution: `${w}x${h}`, orientation: h > w ? 'portrait' : 'landscape' }
}

function toSpot(imp: Imp, auction: Auction, currency: string, receivedAt: number): Spot | undefined {
  const { video, banner, pmp, bidfloor = 0 } = imp
  const media = video ?? banner
  const rate = EUR_RATES.get(imp.bidfloorcur ?? currency)
  const shortest = video?.minduration ?? 5
  const longest = video?.maxduration ?? 15
  if (media === undefined || rate === undefined || bidfloor < 0 || shortest > longest) return undefined
  const floorMicros = imp.bidfloor === undefined ? DEFAULT_FLOOR_MICROS : scale(imp.bidfloor, rate)
  return {
    spot: imp.id,
    media: video === undefined ? 'image' : 'video',
    mimes: media.mimes,
    seconds: [shortest, longest],
    floorMicros,
    impressionsMilli: imp.qty?.multiplier ?? 1000,
    playAt: imp.dt === undefined ? receivedAt + 60_000 : imp.dt * 1000,
    open: pmp?.private_auction !== 1,
    deals: (pmp?.deals ?? []).map((deal) => toDeal(deal, auction, rate, floorMicros)),
  }
}

function toDeal({ id, bidfloor, at, wseat }: Deal, auction: Auction, rate: number, spotFloor: number): Spot['deals'][number] {
  return {
    deal: id,
    floorMicros: bidfloor === undefined ? spotFloor : scale(bidfloor, rate),
    pricing: (at === undefined ? undefined : AUCTIONS.get(at)) ?? auction,
    seats: wseat ?? [],
  }
}

/** `a * b / 1_000_000`, rounded down. */
function scale(a: number, b: number): number {
  return Math.floor((a * b) / 1_000_000)
}

function firstKnown(names: string[], known: Map<string, string>): string | undefined {
  for (const name of names) {
    const value = known.get(name)
    if (value !== undefined) return value
  }
  return undefined
}

function blockedCategories(codes: string[]): string[] {
  const categories: string[] = []
  for (const code of codes) {
    const category = CATEGORIES.get(code.split('-')[0]!)
    if (category !== undefined && !categories.includes(category)) categories.push(category)
  }
  return categories
}
