import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { COUNTRIES, type Screen, VENUES, makePool } from '../../lib/ts/pool.ts'
import { translate } from './translate.ts'

const NOW = 1_798_000_000_000
const COUNT = 4096
const COUNTRY_CODES = ['AUT', 'BEL', 'DNK', 'EST', 'ESP', 'FIN', 'FRA', 'GBR', 'IRL', 'NLD', 'NOR', 'SWE']
/** In the order of the pool's venues. */
const VENUE_TYPES = [
  'transit.airports',
  'transit.buses.shelter',
  'leisure.cafes',
  'leisure.cinemas',
  'health.gyms',
  'retail.malls',
  'transit.subway',
  'office.lobbies',
  'retail.gas_stations',
  'leisure.bars',
  'transit.train_stations',
  'retail.convenience',
  'leisure.stadiums',
  'outdoor.urban_panels',
  'retail.grocery',
  'education.colleges',
]
const CATEGORIES = ['IAB7-39', 'IAB7-42', 'IAB8-5', 'IAB8-18', 'IAB9-7', 'IAB11-4', 'IAB14-1', 'IAB23', 'IAB25-3', 'IAB26', 'IAB24']
const CURRENCIES = ['EUR', 'GBP', 'DKK', 'NOK', 'SEK']
const PUBLISHERS = ['Café Média', 'Nordlicht "Außen"', 'Señal & Co', 'Big Screen 🎬']
const USER_AGENT = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2'

/** One request in ten is broken, in one of ten ways. */
type Defect = 'none' | 'cut' | 'type' | 'id' | 'dooh' | 'tmax' | 'at' | 'cur' | 'venue' | 'imp' | 'media'
const DEFECTS: Defect[] = ['cut', 'type', 'id', 'dooh', 'tmax', 'at', 'cur', 'venue', 'imp', 'media']

type Json = string | number | undefined | Json[] | { [name: string]: Json }

function pick<T>(rng: Rng, from: T[]): T {
  return from[rng.below(from.length)]!
}

function repeat<T>(count: number, make: (n: number) => T): T[] {
  return Array.from({ length: count }, (_, n) => make(n))
}

/** Every second time on average. */
function maybe<T>(rng: Rng, make: () => T): T | undefined {
  return rng.below(2) === 0 ? make() : undefined
}

/** Keys are in alphabetical order, the order in which Go and Rust write their maps. */
function makeRequest(rng: Rng, s: Screen): string {
  const defect = rng.below(10) === 0 ? pick(rng, DEFECTS) : 'none'
  const request: Json = {
    at: defect === 'at' ? 7 : maybe(rng, () => 1 + rng.below(3)),
    badv: maybe(rng, () => repeat(rng.below(6), () => `brand${rng.below(500)}.example`)),
    bcat: maybe(rng, () => repeat(rng.below(8), () => pick(rng, CATEGORIES))),
    cur: defect === 'cur' ? ['XBT'] : maybe(rng, () => [pick(rng, CURRENCIES), 'USD']),
    device: rng.below(8) === 0 ? undefined : makeDevice(rng, s),
    dooh: defect === 'dooh' ? undefined : makeDooh(rng, s, defect),
    id: defect === 'id' ? undefined : makeId(rng),
    imp: defect === 'imp' ? [] : repeat(1 + rng.below(4), (n) => makeImp(rng, s, n + 1, defect)),
    regs: { coppa: 0, ext: { gdpr: rng.below(2) }, gpp_sid: [2, 6] },
    source: maybe(rng, () => makeSource(rng)),
    test: maybe(rng, () => rng.below(2)),
    tmax: defect === 'tmax' ? 40 : defect === 'type' ? '120' : maybe(rng, () => 100 + rng.below(400)),
  }
  const text = JSON.stringify(request)
  return defect === 'cut' ? text.slice(0, -1) : text
}

function makeId(rng: Rng): string {
  return repeat(4, () => String(10_000_000 + rng.below(90_000_000))).join('-')
}

function makeDevice(rng: Rng, s: Screen): Json {
  return {
    devicetype: 8,
    geo: maybe(rng, () => ({
      city: s.city,
      country: COUNTRY_CODES[COUNTRIES.indexOf(s.country)]!,
      lat: Math.floor(s.lat * 1_000_000),
      lon: Math.floor(s.lon * 1_000_000),
      type: 1,
    })),
    h: s.height,
    ifa: makeId(rng),
    ip: `10.${rng.below(256)}.${rng.below(256)}.${rng.below(256)}`,
    os: 'Linux',
    ua: USER_AGENT,
    w: s.width,
  }
}

function makeDooh(rng: Rng, s: Screen, defect: Defect): Json {
  const venue = VENUE_TYPES[VENUES.indexOf(s.venue)]!
  return {
    domain: 'screens.example.com',
    id: s.code,
    name: s.name,
    publisher: { id: `pub-${rng.below(200)}`, name: pick(rng, PUBLISHERS) },
    venuetype: defect === 'venue' ? ['space.station'] : ['partner.custom', venue],
    venuetypetax: 1,
  }
}

function makeSource(rng: Rng): Json {
  return {
    fd: 1,
    schain: {
      complete: 1,
      nodes: repeat(1 + rng.below(3), (n) => ({ asi: `ssp${n}.example`, hp: 1, sid: String(rng.below(100_000)) })),
      ver: '1.0',
    },
    tid: makeId(rng),
  }
}

function makeImp(rng: Rng, s: Screen, number: number, defect: Defect): Json {
  const media = defect === 'media' ? 'none' : rng.below(3) === 0 ? 'banner' : 'video'
  return {
    banner: media === 'banner' ? { h: s.height, mimes: ['image/jpeg', 'image/png'], w: s.width } : undefined,
    bidfloor: maybe(rng, () => rng.below(20_000_000) - 500_000),
    bidfloorcur: maybe(rng, () => pick(rng, CURRENCIES)),
    dt: maybe(rng, () => NOW / 1000 + rng.below(600)),
    id: String(number),
    instl: 1,
    pmp: maybe(rng, () => ({
      deals: repeat(1 + rng.below(3), () => ({
        at: maybe(rng, () => 1 + rng.below(3)),
        bidfloor: maybe(rng, () => rng.below(20_000_000)),
        id: `deal-${rng.below(5000)}`,
        wseat: maybe(rng, () => repeat(1 + rng.below(3), () => `seat-${rng.below(90)}`)),
      })),
      private_auction: rng.below(2),
    })),
    qty: maybe(rng, () => ({ multiplier: 100 + rng.below(20_000), sourcetype: 1 })),
    secure: 1,
    video:
      media === 'video'
        ? {
            h: s.height,
            maxduration: maybe(rng, () => 10 + rng.below(20)),
            mimes: ['video/mp4', 'video/webm'],
            minduration: maybe(rng, () => 3 + rng.below(9)),
            protocols: [2, 3, 5, 6],
            w: s.width,
          }
        : undefined,
  }
}

const encoder = new TextEncoder()

const setup = new Rng(3)
const requests = makePool(COUNT, 1).map((screen) => makeRequest(setup, screen))

run((i) => {
  const hash = new Hash()
  const start = new Rng(i).below(COUNT)
  for (let k = 0; k < 3000; k++) {
    const translated = translate(requests[(start + k) % COUNT]!, NOW + 60_000 * i + k)
    const bytes = encoder.encode(JSON.stringify(translated))
    if (i % 8 === 7) hash.addBytes(bytes)
    else hash.add(bytes.length)
  }
  return hash.value
})
