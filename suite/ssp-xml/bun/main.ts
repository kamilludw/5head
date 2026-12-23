import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makePool } from '../../lib/ts/pool.ts'
import type { Ad } from '../ts/ad.ts'
import { damage, drawAd, pick } from '../ts/adserver.ts'
import { type Ending, type Request, type Resolution, hashResolution, pickMedia } from '../ts/resolution.ts'
import { ValueError, readDocument, writeDocument } from './ad.ts'

const CHAINS = 1000
const POOL_SIZE = 2000
const MAX_WRAPPERS = 5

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
    // How the document is written; Bun has one way only.
    rng.below(2)
    rng.below(2)
    const xml = writeDocument(isLast && flaw === 1 ? undefined : ad)
    if (!isLast) server.set(urlOf(hop), xml)
    else if (flaw !== 0) server.set(urlOf(hop), damage(xml, flaw))
  }
  return { screen, maxBitrate, url: urlOf(0) }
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
      if (error instanceof SyntaxError) return end({ outcome: 'malformed', fault: 'syntax' })
      if (error instanceof ValueError) return end({ outcome: 'malformed', fault: 'value' })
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

const pool = makePool(POOL_SIZE, 5)

run((i) => {
  const rng = new Rng(i)
  const server = new Map<string, string>()
  const requests = Array.from({ length: CHAINS }, (_, chain) => publish(server, rng, chain, i))
  const hash = new Hash()
  for (const request of requests) hashResolution(hash, resolve(server, request))
  return hash.value
})
