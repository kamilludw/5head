import { Hash } from '../../lib/ts/bench.ts'
import type { Screen } from '../../lib/ts/pool.ts'

export const FIELDS = [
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
export type Value = Screen[Field]

export type Change<F extends Field = Field> = { field: F; from: Screen[F]; to: Screen[F] }
type ScreenChange = { code: string; changes: Change[] }
export type Patch = { removed: string[]; added: Screen[]; changed: ScreenChange[] }

export function indexByCode(screens: Screen[]): Map<string, Screen> {
  return new Map(screens.map((s) => [s.code, s]))
}

function applyChange<F extends Field>(screen: Screen, { field, to }: Change<F>): void {
  screen[field] = to
}

export function apply(older: Screen[], patch: Patch): Screen[] {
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

export function hashPatch(patch: Patch): number {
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
