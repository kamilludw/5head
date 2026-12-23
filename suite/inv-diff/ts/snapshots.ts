import { Rng } from '../../lib/ts/bench.ts'
import { type Screen, TAGS, VENUES, makePool } from '../../lib/ts/pool.ts'

export const NIGHTS = 8
const FIRST_NIGHT = 20_000
const JOINING = 400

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

export function makeSnapshot(night: number): Screen[] {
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
