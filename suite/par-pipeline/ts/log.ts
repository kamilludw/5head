import { Hash, Rng } from '../../lib/ts/bench.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'

export const BLOCKS = 600
export const BLOCK_LINES = 500
export const CAMPAIGNS = 400
const SCREENS = 5000

export function makeScreens(): Screen[] {
  return makePool(SCREENS, 1)
}

export function campaignName(n: number): string {
  return `cmp-${String(n).padStart(3, '0')}`
}

export function sign(screen: string, campaign: string, time: number, shownMs: number): number {
  const hash = new Hash()
  hash.addString(screen)
  hash.addString(campaign)
  hash.add(time)
  hash.add(shownMs)
  return hash.value
}

/** Eight hexadecimal digits. */
export function formatSignature(signature: number): string {
  return signature.toString(16).padStart(8, '0')
}

/** Blocks of lines, as text. */
export function makeLog(): string[] {
  const screens = makeScreens()
  const rng = new Rng(3)
  let time = 1_790_000_000
  const makeLine = () => {
    time += rng.below(6)
    const u = rng.float()
    let screen = screens[Math.floor(u * u * SCREENS)]!.code
    const campaign = campaignName(rng.below(CAMPAIGNS))
    const shownMs = 1000 + rng.below(14_000)
    const status = rng.below(50) === 0 ? 'failed' : 'ok'
    const damage = rng.below(60)
    if (damage === 2) screen = 'SCR-999999'
    let signature = sign(screen, campaign, time, shownMs)
    if (damage === 1) signature = (signature ^ 1) >>> 0
    const line = [time, screen, campaign, shownMs, status, formatSignature(signature)].join('|')
    return damage === 0 ? line.slice(0, rng.below(line.length)) : line
  }
  return Array.from({ length: BLOCKS }, () => Array.from({ length: BLOCK_LINES }, makeLine).join('\n'))
}
