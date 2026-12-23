import type { Rng } from '../../lib/ts/bench.ts'

const WORDS = 20_000
export const TEXTS = 30_000
export const LIVE = 20_000
const SYLLABLES = ['ba', 'cor', 'den', 'el', 'fi', 'gra', 'hu', 'in', 'jo', 'kel', 'li', 'mon', 'ne', 'or', 'pa', 'qui', 'ra', 'sto', 'ti', 'ul', 'ver', 'wa', 'xe', 'zo']
const SEPARATORS = [' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ', ', '. ', '-']

export function makeWords(rng: Rng): string[] {
  return Array.from({ length: WORDS }, () => {
    let word = ''
    for (let n = 2 + rng.below(3); n > 0; n--) word += SYLLABLES[rng.below(24)]!
    return word
  })
}

export function makeText(rng: Rng, words: string[], count: number): string {
  let text = ''
  for (let n = 0; n < count; n++) {
    const u = rng.float()
    const word = words[Math.floor(u * u * u * WORDS)]!
    text += rng.below(8) === 0 ? word[0]!.toUpperCase() + word.slice(1) : word
    if (n < count - 1) text += SEPARATORS[rng.below(16)]!
  }
  return text
}
