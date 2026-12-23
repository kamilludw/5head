import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos } from '../../lib/ts/math.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'

const SCREENS = 20_000
const ENTRIES_PER_ITERATION = 20_000

const MIN_LAT = 36
const MIN_LON = -10
const CELL_DEGREES = 0.0025
const COLUMNS = 16_000

const MAX_METRES = 100
const METRES_PER_DEGREE = 111_195
const RADIAN = 0.017453292519943295

type Entry = { id: number; name: string; lat: number; lon: number }

/** An entry made ready for comparison. */
type Listing = { id: number; name: string; trigrams: number[]; lat: number; lon: number; cosLat: number }

type Links = { clusters: Clusters; compared: number; matched: number; totalSimilarity: number }

// --- Names

/** Of a lower-case character: a letter, a digit or a space. */
function fold(char: string): string {
  if ((char >= 'a' && char <= 'z') || (char >= '0' && char <= '9')) return char
  switch (char) {
    case 'á':
    case 'à':
    case 'ä':
    case 'å':
      return 'a'
    case 'é':
    case 'è':
    case 'ë':
      return 'e'
    case 'ó':
    case 'ö':
    case 'ø':
      return 'o'
    case 'ú':
    case 'ü':
      return 'u'
    default:
      return ' '
  }
}

function isNoise(word: string): boolean {
  return word === 'the' || word === 'screen' || word === 'digital'
}

function spellOut(word: string): string {
  switch (word) {
    case 'st':
    case 'str':
      return 'street'
    case 'stn':
      return 'station'
    case 'mkt':
      return 'market'
    case 'brg':
      return 'bridge'
    case 'cstl':
      return 'castle'
    default:
      return word
  }
}

function normalise(name: string): string {
  let folded = ''
  for (const char of name.toLowerCase()) folded += fold(char)
  return folded
    .split(' ')
    .filter((word) => word !== '' && !isNoise(word))
    .map(spellOut)
    .join(' ')
}

function digitOf(char: number): number {
  if (char === 32) return 0
  return char >= 97 ? char - 96 : char - 48 + 27
}

/** Sorted, without repeats. */
function trigramsOf(name: string): number[] {
  const padded = ` ${name} `
  const trigrams: number[] = []
  for (let i = 0; i + 3 <= padded.length; i++) {
    const [a, b, c] = [digitOf(padded.charCodeAt(i)), digitOf(padded.charCodeAt(i + 1)), digitOf(padded.charCodeAt(i + 2))]
    trigrams.push((a * 37 + b) * 37 + c)
  }
  trigrams.sort((a, b) => a - b)
  return trigrams.filter((trigram, i) => trigram !== trigrams[i - 1])
}

/** Shared over all, of two sorted lists. */
function similarity(a: number[], b: number[]): number {
  let shared = 0
  let i = 0
  let j = 0
  while (i < a.length && j < b.length) {
    const [x, y] = [a[i]!, b[j]!]
    if (x === y) shared++
    if (x <= y) i++
    if (y <= x) j++
  }
  return shared / (a.length + b.length - shared)
}

// --- Linking

/** Union-find; the root of a cluster is its earliest member. */
class Clusters {
  private readonly parents: Int32Array

  constructor(size: number) {
    this.parents = Int32Array.from({ length: size }, (_, n) => n)
  }

  rootOf(member: number): number {
    const { parents } = this
    let n = member
    while (parents[n]! !== n) {
      parents[n] = parents[parents[n]!]!
      n = parents[n]!
    }
    return n
  }

  join(a: number, b: number): void {
    const [rootA, rootB] = [this.rootOf(a), this.rootOf(b)]
    this.parents[Math.max(rootA, rootB)] = Math.min(rootA, rootB)
  }
}

function toListing({ id, name, lat, lon }: Entry): Listing {
  const normalised = normalise(name)
  return { id, name: normalised, trigrams: trigramsOf(normalised), lat, lon, cosLat: cos(lat * RADIAN) }
}

function isNear(a: Listing, b: Listing): boolean {
  const dy = (a.lat - b.lat) * METRES_PER_DEGREE
  const dx = (a.lon - b.lon) * METRES_PER_DEGREE * a.cosLat
  return dx * dx + dy * dy <= MAX_METRES * MAX_METRES
}

function link(listings: Listing[], threshold: number): Links {
  const links = { clusters: new Clusters(listings.length), compared: 0, matched: 0, totalSimilarity: 0 }
  const cells = new Map<number, number[]>()
  for (const [n, listing] of listings.entries()) {
    const row = Math.floor((listing.lat - MIN_LAT) / CELL_DEGREES)
    const column = Math.floor((listing.lon - MIN_LON) / CELL_DEGREES)
    for (let r = row - 1; r <= row + 1; r++) {
      for (let c = column - 1; c <= column + 1; c++) {
        for (const earlier of cells.get(r * COLUMNS + c) ?? []) {
          const other = listings[earlier]!
          if (!isNear(listing, other)) continue
          links.compared++
          const score = similarity(listing.trigrams, other.trigrams)
          if (score < threshold) continue
          links.matched++
          links.totalSimilarity += score
          links.clusters.join(n, earlier)
        }
      }
    }
    const cell = row * COLUMNS + column
    const members = cells.get(cell)
    if (members === undefined) cells.set(cell, [n])
    else members.push(n)
  }
  return links
}

function hashClusters(hash: Hash, listings: Listing[], clusters: Clusters): void {
  const sizes = new Int32Array(listings.length)
  const survivors: Listing[] = [...listings]
  for (const [n, listing] of listings.entries()) {
    const root = clusters.rootOf(n)
    sizes[root]!++
    if (listing.name.length > survivors[root]!.name.length) survivors[root] = listing
  }
  for (const [root, listing] of listings.entries()) {
    if (sizes[root]! < 2) continue
    hash.add(listing.id)
    hash.add(sizes[root]!)
    hash.add(survivors[root]!.id)
    hash.addString(survivors[root]!.name)
  }
}

// --- The feed

const SHORT_FORMS = [
  ['Street', 'St.'],
  ['Street', 'Str'],
  ['Station', 'Stn'],
  ['Market', 'Mkt'],
  ['Bridge', 'Brg'],
  ['Castle', 'Cstl'],
] as const
const ACCENTS = [
  ['a', 'å'],
  ['o', 'ø'],
  ['e', 'é'],
  ['u', 'ü'],
] as const

function layOut(layout: number, name: string, { city, venue }: Screen): string {
  if (layout === 0) return `${venue} ${name} (${city})`
  if (layout === 1) return `${name}, ${city} - ${venue}`
  return `The ${venue} screen, ${name}, ${city}`
}

function messyName(rng: Rng, screen: Screen): string {
  const [long, short] = SHORT_FORMS[rng.below(SHORT_FORMS.length)]!
  let name = layOut(rng.below(3), screen.name.replace(long, short), screen)
  const accent = ACCENTS[rng.below(8)]
  if (accent !== undefined) name = name.replaceAll(accent[0], accent[1])
  const letterCase = rng.below(4)
  if (letterCase === 0) name = name.toUpperCase()
  else if (letterCase === 1) name = name.toLowerCase()
  const typo = rng.below(4)
  const at = rng.below(name.length - 1)
  if (typo === 0) return name.slice(0, at) + name[at + 1]! + name[at]! + name.slice(at + 2)
  if (typo === 1) return name.slice(0, at) + name.slice(at + 1)
  return name
}

function makeFeed(): Entry[] {
  const rng = new Rng(55)
  const feed: Entry[] = []
  for (const screen of makePool(SCREENS, 4)) {
    const { lat, lon } = screen
    feed.push({ id: 0, name: `${screen.name}, ${screen.city} ${screen.venue}`, lat, lon })
    const copies = rng.below(3) === 0 ? 1 + rng.below(3) : 0
    for (let copy = 0; copy < copies; copy++) {
      const name = messyName(rng, screen)
      feed.push({ id: 0, name, lat: lat + (rng.float() - 0.5) * 0.0012, lon: lon + (rng.float() - 0.5) * 0.0012 })
    }
  }
  for (let n = feed.length - 1; n > 0; n--) {
    const other = rng.below(n + 1)
    const entry = feed[n]!
    feed[n] = feed[other]!
    feed[other] = entry
  }
  for (const [n, entry] of feed.entries()) entry.id = n + 1
  return feed
}

const feed = makeFeed()

run((i) => {
  const rng = new Rng(i)
  const first = rng.below(feed.length - ENTRIES_PER_ITERATION)
  const threshold = 0.55 + rng.float() * 0.25
  const listings = feed.slice(first, first + ENTRIES_PER_ITERATION).map(toListing)
  const { clusters, compared, matched, totalSimilarity } = link(listings, threshold)
  const hash = new Hash()
  hash.add(compared)
  hash.add(matched)
  hash.addFloat(totalSimilarity)
  hashClusters(hash, listings, clusters)
  return hash.value
})
