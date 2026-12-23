import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, hourlyImpressions, makePool } from '../../lib/ts/pool.ts'

const SCREENS = 8000
const BLOCKS = ['00-04', '04-08', '08-12', '12-16', '16-20', '20-24']
const BLOCK_HOURS = 4
const COMBINATIONS = 16

/** One screen in one block of hours. */
type Cell = { country: string; venue: string; size: string; block: string; floorCents: number; impressions: number }
type Sale = { cell: Cell; sold: number; revenueCents: number }

type Group = { cells: number; impressions: number; sold: number; revenueCents: number; highestFloor: number }
type Line = Group & { key: string; fill: number; perThousand: number; runningShare: number }

function toCells(screen: Screen): Cell[] {
  const { country, venue, width, height, floorCents } = screen
  const totals = BLOCKS.map(() => 0)
  for (const [hour, impressions] of hourlyImpressions(screen).entries()) {
    totals[Math.floor((hour % 24) / BLOCK_HOURS)]! += impressions
  }
  return BLOCKS.map((block, b) => ({
    country,
    venue,
    size: `${width}x${height}`,
    block,
    floorCents,
    impressions: totals[b]!,
  })).filter((cell) => cell.impressions > 0)
}

function sell(rng: Rng, cells: Cell[]): Sale[] {
  const maxFloor = 800 + rng.below(1200)
  const busy = 20 + rng.below(60)
  return cells
    .filter((cell) => cell.floorCents <= maxFloor)
    .map((cell) => {
      const share = Math.min(busy + rng.below(41), 100)
      const sold = Math.floor((cell.impressions * share) / 100)
      return { cell, sold, revenueCents: Math.floor((sold * cell.floorCents) / 1000) }
    })
}

/** The group a cell belongs to in the combination `mask`. */
function keyOf({ country, venue, size, block }: Cell, mask: number): string {
  return `${mask & 8 ? country : '*'}|${mask & 4 ? venue : '*'}|${mask & 2 ? size : '*'}|${mask & 1 ? block : '*'}`
}

/** One map of groups per combination. */
function rollUp(sales: Sale[]): Map<string, Group>[] {
  const cube = Array.from({ length: COMBINATIONS }, () => new Map<string, Group>())
  for (const { cell, sold, revenueCents } of sales) {
    for (const [mask, groups] of cube.entries()) {
      const key = keyOf(cell, mask)
      let group = groups.get(key)
      if (group === undefined) {
        group = { cells: 0, impressions: 0, sold: 0, revenueCents: 0, highestFloor: 0 }
        groups.set(key, group)
      }
      group.cells++
      group.impressions += cell.impressions
      group.sold += sold
      group.revenueCents += revenueCents
      group.highestFloor = Math.max(group.highestFloor, cell.floorCents)
    }
  }
  return cube
}

function report(cube: Map<string, Group>[]): Line[] {
  return cube.flatMap((groups) => {
    const sorted = [...groups].sort(([keyA, a], [keyB, b]) => b.revenueCents - a.revenueCents || (keyA < keyB ? -1 : 1))
    const total = sorted.reduce((sum, [, group]) => sum + group.revenueCents, 0)
    let running = 0
    return sorted.map(([key, group]) => {
      const { impressions, sold, revenueCents } = group
      running += revenueCents
      return {
        ...group,
        key,
        fill: sold / impressions,
        perThousand: sold === 0 ? 0 : (revenueCents * 1000) / sold,
        runningShare: total === 0 ? 0 : running / total,
      }
    })
  })
}

const cells = makePool(SCREENS, 9).flatMap(toCells)

run((i) => {
  const lines = report(rollUp(sell(new Rng(i), cells)))
  const hash = new Hash()
  hash.add(lines.length)
  for (const line of lines) {
    hash.addString(line.key)
    hash.add(line.cells)
    hash.add(line.impressions)
    hash.add(line.sold)
    hash.add(line.revenueCents)
    hash.add(line.highestFloor)
    hash.addFloat(line.fill)
    hash.addFloat(line.perThousand)
    hash.addFloat(line.runningShare)
  }
  return hash.value
})
