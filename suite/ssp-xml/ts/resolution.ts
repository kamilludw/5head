import type { Hash } from '../../lib/ts/bench.ts'
import type { Screen } from '../../lib/ts/pool.ts'
import type { Inline, Linear, Media, Tracking } from './ad.ts'
import { FAULTS, type Fault } from './xml.ts'

export type Request = { screen: Screen; maxBitrate: number; url: string }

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
export type Ending = { outcome: 'ok'; play: Play } | { outcome: 'malformed'; fault: Fault } | { outcome: Exclude<Outcome, 'ok' | 'malformed'> }
export type Resolution = { ending: Ending; documents: number; impressions: string[]; trackings: Tracking[]; errors: string[] }

/** The playable file nearest to the screen in size, then the one with the highest bit rate, then the first. */
export function pickMedia(media: Media[], { screen, maxBitrate }: Request): Media | undefined {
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

export function hashResolution(hash: Hash, { ending, documents, impressions, trackings, errors }: Resolution): void {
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
