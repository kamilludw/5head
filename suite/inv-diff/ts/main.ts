import { Rng, run } from '../../lib/ts/bench.ts'
import type { Screen } from '../../lib/ts/pool.ts'
import { type Change, FIELDS, type Patch, type Value, apply, hashPatch, indexByCode } from './patch.ts'
import { NIGHTS, makeSnapshot } from './snapshots.ts'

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

function prove(older: Screen[], newer: Screen[], patch: Patch): void {
  const result = apply(older, patch)
  const { removed, added, changed } = diff(result, newer)
  if (result.length !== newer.length || removed.length + added.length + changed.length > 0) {
    throw new Error('the patch does not lead to the new snapshot')
  }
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
