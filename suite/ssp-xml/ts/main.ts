import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'
import { type Ad, type Inline, type Linear, type Media, type Tracking, readDocument, writeDocument } from './ad.ts'
import { FAULTS, type Fault, XmlError } from './xml.ts'

const CHAINS = 1000
const POOL_SIZE = 2000
const MAX_WRAPPERS = 5

const SYSTEMS = ['Ad Relay', 'Bits & Bids', "Réseau d'écrans", 'Open <Screen> Exchange']
const TITLES = [
  'Summer "sale": 20% off',
  'Café & bar',
  'Nybagt brød <hver dag>',
  "L'été arrive",
  'Kaffee für 2 €',
  'Grand opening 🎉 on Friday',
  'Winter tyres',
  'Zażółć gęślą jaźń',
]
const ADVERTISERS = ['Bakery', 'Corner Café', 'Møbler & Lys', 'Tyres > Wheels', 'City Zoo', "Farmer's Market"]
const EVENTS = ['start', 'firstQuartile', 'midpoint', 'thirdQuartile', 'complete']
const SECONDS = [10, 15, 20, 30]
const TYPES = ['video/mp4', 'video/mp4', 'video/webm', 'image/jpeg']
const SIZES = [
  [1080, 1920],
  [1920, 1080],
  [768, 1366],
  [1366, 768],
  [1280, 720],
  [540, 960],
  [2160, 3840],
  [3840, 2160],
] as const

type Request = { screen: Screen; maxBitrate: number; url: string }

const OUTCOMES = ['ok', 'missing', 'malformed', 'empty', 'refused', 'tooDeep', 'noMedia'] as const
type Outcome = (typeof OUTCOMES)[number]
const ERROR_CODES: Record<Outcome, number> = {
  ok: 0,
  missing: 301,
  malformed: 100,
  empty: 303,
  refused: 302,
  tooDeep: 302,
  noMedia: 403,
}

type Play = { system: string; body: Inline; linear: Linear; media: Media }
type Ending = { outcome: 'ok'; play: Play } | { outcome: 'malformed'; fault: Fault } | { outcome: Exclude<Outcome, 'ok' | 'malformed'> }
type Resolution = { ending: Ending; documents: number; impressions: string[]; trackings: Tracking[]; errors: string[] }

// --- The ad server

function pick<T>(rng: Rng, from: readonly T[]): T {
  return from[rng.below(from.length)]!
}

function trackUrl(rng: Rng, kind: string, id: string): string {
  return `https://track.example/${kind}?ad=${id}&r=${rng.next().toString(16)}`
}

function drawMedia(rng: Rng, url: string): Media {
  const type = pick(rng, TYPES)
  const streaming = rng.below(5) === 0
  const [width, height] = pick(rng, SIZES)
  return { type, streaming, width, height, bitrate: 500 + rng.below(100) * 100, url: `${url}?w=${width}&h=${height}` }
}

/** `next` is the URL a wrapper points to; an inline ad has none. */
function drawAd(rng: Rng, chain: number, hop: number, next: string | undefined): Ad {
  const id = `${chain}-${hop}`
  const system = pick(rng, SYSTEMS)
  const errors = Array.from({ length: rng.below(2) }, () => `${trackUrl(rng, 'error', id)}&code=[ERRORCODE]`)
  const impressions = Array.from({ length: 1 + rng.below(3) }, () => trackUrl(rng, 'impression', id))
  const trackings = EVENTS.map((event) => ({ event, url: trackUrl(rng, event, id) }))
  const linear: Linear = { seconds: 0, clickThrough: '', trackings, media: [] }
  if (next !== undefined) {
    return { id, system, errors, impressions, linear, body: { kind: 'wrapper', next, mayFollow: rng.below(20) !== 0 } }
  }
  const title = pick(rng, TITLES)
  const advertiser = pick(rng, ADVERTISERS)
  const body: Inline = { kind: 'inline', title, advertiser, priceCents: 50 + rng.below(5000) }
  linear.seconds = pick(rng, SECONDS)
  linear.clickThrough = trackUrl(rng, 'click', id)
  linear.media = Array.from({ length: 6 + rng.below(8) }, (_, k) => drawMedia(rng, `https://cdn.example/${chain}/${k}`))
  return { id, system, errors, impressions, linear, body }
}

function damage(xml: string, flaw: number): string {
  if (flaw === 2) return xml.slice(0, xml.lastIndexOf('</Creative>'))
  if (flaw === 3) return xml.replace('</AdSystem>', '</AdSytem>')
  if (flaw === 4) return xml.replace('<AdSystem>', '<AdSystem>&nbsp;')
  if (flaw === 5) return xml.replace('bitrate="', 'bitrate="x')
  return xml
}

/** Puts the documents of one chain on the server. */
function publish(server: Map<string, string>, rng: Rng, chain: number, round: number): Request {
  const urlOf = (hop: number) => `https://ads.example/v?chain=${chain}&hop=${hop}&t=${round}`
  const screen = pick(rng, pool)
  const maxBitrate = 4000 + rng.below(8000)
  const few = rng.below(4)
  const wrappers = rng.below(50) === 0 ? 7 : few
  const flaw = rng.below(40)
  for (let hop = 0; hop <= wrappers; hop++) {
    const isLast = hop === wrappers
    const ad = drawAd(rng, chain, hop, isLast ? undefined : urlOf(hop + 1))
    const cdata = rng.below(2) === 0
    const references = rng.below(2) === 0
    const xml = writeDocument(isLast && flaw === 1 ? undefined : ad, { cdata, references })
    if (!isLast) server.set(urlOf(hop), xml)
    else if (flaw !== 0) server.set(urlOf(hop), damage(xml, flaw))
  }
  return { screen, maxBitrate, url: urlOf(0) }
}

// --- Resolving

/** The playable file nearest to the screen in size, then the one with the highest bit rate, then the first. */
function pickMedia(media: Media[], { screen, maxBitrate }: Request): Media | undefined {
  let best: Media | undefined
  let bestDistance = Infinity
  for (const file of media) {
    if (file.type !== 'video/mp4' || file.streaming || file.bitrate > maxBitrate) continue
    if (file.height > file.width !== screen.height > screen.width) continue
    const distance = Math.abs(file.width - screen.width) + Math.abs(file.height - screen.height)
    if (best === undefined || distance < bestDistance || (distance === bestDistance && file.bitrate > best.bitrate)) {
      best = file
      bestDistance = distance
    }
  }
  return best
}

function resolve(server: Map<string, string>, request: Request): Resolution {
  const resolution: Omit<Resolution, 'ending'> = { documents: 0, impressions: [], trackings: [], errors: [] }
  const end = (ending: Ending): Resolution => ({ ...resolution, ending })
  let { url } = request
  let mayFollow = true
  while (resolution.documents <= MAX_WRAPPERS) {
    const xml = server.get(url)
    if (xml === undefined) return end({ outcome: 'missing' })
    resolution.documents++
    let ad: Ad | undefined
    try {
      ad = readDocument(xml)
    } catch (error) {
      if (error instanceof XmlError) return end({ outcome: 'malformed', fault: error.fault })
      throw error
    }
    if (ad === undefined) return end({ outcome: 'empty' })
    const { system, linear, body } = ad
    resolution.impressions.push(...ad.impressions)
    resolution.trackings.push(...linear.trackings)
    resolution.errors.push(...ad.errors)
    if (body.kind === 'inline') {
      const media = pickMedia(linear.media, request)
      return end(media === undefined ? { outcome: 'noMedia' } : { outcome: 'ok', play: { system, body, linear, media } })
    }
    if (!mayFollow) return end({ outcome: 'refused' })
    mayFollow = body.mayFollow
    url = body.next
  }
  return end({ outcome: 'tooDeep' })
}

function hashResolution(hash: Hash, { ending, documents, impressions, trackings, errors }: Resolution): void {
  hash.add(OUTCOMES.indexOf(ending.outcome))
  hash.add(documents)
  hash.add(ending.outcome === 'malformed' ? FAULTS.indexOf(ending.fault) + 1 : 0)
  hash.add(impressions.length)
  for (const url of impressions) hash.addString(url)
  hash.add(trackings.length)
  for (const { event, url } of trackings) {
    hash.addString(event)
    hash.addString(url)
  }
  if (ending.outcome !== 'ok') {
    const code = String(ERROR_CODES[ending.outcome])
    hash.add(errors.length)
    for (const url of errors) hash.addString(url.replace('[ERRORCODE]', code))
    return
  }
  const { system, body, linear, media } = ending.play
  hash.addString(system)
  hash.addString(body.title)
  hash.addString(body.advertiser)
  hash.add(body.priceCents)
  hash.add(linear.seconds)
  hash.addString(linear.clickThrough)
  hash.addString(media.url)
  hash.add(media.bitrate)
}

const pool = makePool(POOL_SIZE, 5)

run((i) => {
  const rng = new Rng(i)
  const server = new Map<string, string>()
  const requests = Array.from({ length: CHAINS }, (_, chain) => publish(server, rng, chain, i))
  const hash = new Hash()
  for (const request of requests) hashResolution(hash, resolve(server, request))
  return hash.value
})
