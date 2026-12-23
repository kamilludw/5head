import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, TAGS, VENUES, makePool } from '../../lib/ts/pool.ts'

const NIGHTS = 8
const FIRST_NIGHT = 20_000
const JOINING = 400

const FIELDS = [
  'name',
  'country',
  'city',
  'lat',
  'lon',
  'venue',
  'width',
  'height',
  'floorCents',
  'weeklyImpressions',
  'openHour',
  'closeHour',
  'blockedCategories',
  'tags',
] as const satisfies readonly (keyof Screen)[]
type Field = (typeof FIELDS)[number]
type Value = Screen[Field]

type Change<F extends Field = Field> = { field: F; from: Screen[F]; to: Screen[F] }
type ScreenChange = { code: string; changes: Change[] }
type Patch = { removed: string[]; added: Screen[]; changed: ScreenChange[] }

function isSame(a: Value, b: Value): boolean {
  if (!Array.isArray(a) || !Array.isArray(b)) return a === b
  return a.length === b.length && a.every((tag, i) => tag === b[i])
}

function diffScreen(before: Screen, after: Screen): Change[] {
  const changes: Change[] = []
  for (const field of FIELDS) {
    const from = before[field]
    const to = after[field]
    if (!isSame(from, to)) changes.push({ field, from, to })
  }
  return changes
}

function indexByCode(screens: Screen[]): Map<string, Screen> {
  return new Map(screens.map((s) => [s.code, s]))
}

function diff(older: Screen[], newer: Screen[]): Patch {
  const before = indexByCode(older)
  const after = indexByCode(newer)
  const patch: Patch = { removed: [], added: [], changed: [] }
  for (const { code } of older) if (!after.has(code)) patch.removed.push(code)
  for (const screen of newer) {
    const old = before.get(screen.code)
    if (old === undefined) {
      patch.added.push(screen)
      continue
    }
    const changes = diffScreen(old, screen)
    if (changes.length > 0) patch.changed.push({ code: screen.code, changes })
  }
  return patch
}

function applyChange<F extends Field>(screen: Screen, { field, to }: Change<F>): void {
  screen[field] = to
}

function apply(older: Screen[], patch: Patch): Screen[] {
  const removed = new Set(patch.removed)
  const changed = new Map(patch.changed.map(({ code, changes }) => [code, changes]))
  const result: Screen[] = []
  for (const screen of older) {
    if (removed.has(screen.code)) continue
    const changes = changed.get(screen.code)
    if (changes === undefined) {
      result.push(screen)
      continue
    }
    const copy = { ...screen }
    for (const change of changes) applyChange(copy, change)
    result.push(copy)
  }
  for (const screen of patch.added) result.push(screen)
  return result
}

function prove(older: Screen[], newer: Screen[], patch: Patch): void {
  const result = apply(older, patch)
  const { removed, added, changed } = diff(result, newer)
  if (result.length !== newer.length || removed.length + added.length + changed.length > 0) {
    throw new Error('the patch does not lead to the new snapshot')
  }
}

// --- Snapshots

function edit(s: Screen, rng: Rng): void {
  switch (rng.below(9)) {
    case 0:
      s.floorCents = 50 + rng.below(1950)
      break
    case 1:
      s.weeklyImpressions = 500 + rng.below(400_000)
      break
    case 2:
      s.name = `${s.name} ${'ABCD'[rng.below(4)]!}`
      break
    case 3:
      s.lat += (rng.float() - 0.5) * 0.001
      s.lon += (rng.float() - 0.5) * 0.001
      break
    case 4:
      s.venue = VENUES[rng.below(16)]!
      break
    case 5:
      ;[s.width, s.height] = [s.height, s.width]
      break
    case 6:
      s.openHour = rng.below(10)
      s.closeHour = 20 + rng.below(5)
      break
    case 7:
      if (s.tags.length > 2) s.tags = s.tags.slice(1)
      else s.tags = [...s.tags, TAGS[rng.below(32)]!]
      break
    case 8:
      s.blockedCategories ^= 1 << rng.below(24)
      break
  }
}

function shuffle(screens: Screen[], rng: Rng): void {
  for (let i = screens.length - 1; i > 0; i--) {
    const j = rng.below(i + 1)
    ;[screens[i], screens[j]] = [screens[j]!, screens[i]!]
  }
}

function makeSnapshot(night: number): Screen[] {
  const pool = makePool(FIRST_NIGHT + JOINING * (NIGHTS - 1), 4)
  let screens = pool.slice(0, FIRST_NIGHT)
  for (let n = 1; n <= night; n++) {
    const rng = new Rng(100 + n)
    screens = screens.filter(() => rng.below(50) !== 0)
    for (const screen of screens) {
      if (rng.below(20) !== 0) continue
      const edits = 1 + rng.below(3)
      for (let e = 0; e < edits; e++) edit(screen, rng)
    }
    const known = FIRST_NIGHT + JOINING * (n - 1)
    screens.push(...pool.slice(known, known + JOINING))
  }
  shuffle(screens, new Rng(200 + night))
  return screens
}

// --- Hashing

function hashValue(hash: Hash, value: Value): void {
  if (typeof value === 'string') {
    hash.addString(value)
  } else if (typeof value === 'number') {
    hash.addFloat(value)
  } else {
    hash.add(value.length)
    for (const tag of value) hash.addString(tag)
  }
}

function hashPatch(patch: Patch): number {
  const hash = new Hash()
  hash.add(patch.removed.length)
  for (const code of patch.removed) hash.addString(code)
  hash.add(patch.added.length)
  for (const { code } of patch.added) hash.addString(code)
  hash.add(patch.changed.length)
  for (const { code, changes } of patch.changed) {
    hash.addString(code)
    for (const { field, from, to } of changes) {
      hash.add(FIELDS.indexOf(field))
      hashValue(hash, from)
      hashValue(hash, to)
    }
  }
  return hash.value
}

const snapshots = Array.from({ length: NIGHTS }, (_, night) => makeSnapshot(night))

run((i) => {
  const rng = new Rng(i)
  const night = rng.below(NIGHTS)
  const older = snapshots[night]!
  const newer = snapshots[(night + 1 + rng.below(NIGHTS - 1)) % NIGHTS]!
  const patch = diff(older, newer)
  prove(older, newer, patch)
  return hashPatch(patch)
})
