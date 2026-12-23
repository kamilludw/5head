import type { Rng } from '../../lib/ts/bench.ts'
import type { Ad, Inline, Linear, Media } from './ad.ts'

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

export function pick<T>(rng: Rng, from: readonly T[]): T {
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
export function drawAd(rng: Rng, chain: number, hop: number, next: string | undefined): Ad {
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

export function damage(xml: string, flaw: number): string {
  if (flaw === 2) return xml.slice(0, xml.lastIndexOf('</Creative>'))
  if (flaw === 3) return xml.replace('</AdSystem>', '</AdSytem>')
  if (flaw === 4) return xml.replace('<AdSystem>', '<AdSystem>&nbsp;')
  if (flaw === 5) return xml.replace('bitrate="', 'bitrate="x')
  return xml
}
