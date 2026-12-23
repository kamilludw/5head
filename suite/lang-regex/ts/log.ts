import type { Rng } from '../../lib/ts/bench.ts'

const LEVELS = ['DEBUG', 'INFO', 'WARN', 'ERROR']
const CURRENCIES = ['EUR', 'GBP', 'SEK']
const DOMAINS = ['ads.example', 'cdn.example.net', 'media-hub.example', 'play.example.org', 'signs.example.com']
const WORDS = [
  'api', 'arcade', 'assets', 'bright', 'corner', 'creative', 'daily', 'feed', 'harbour', 'live', 'lobby', 'market',
  'metro', 'north', 'panel', 'plan', 'report', 'screen', 'station', 'v2',
]

function pick(rng: Rng, words: string[]): string {
  return words[rng.below(words.length)]!
}

function twoDigits(n: number): string {
  return String(n).padStart(2, '0')
}

function makeDate(rng: Rng): string {
  const month = twoDigits(1 + rng.below(12))
  const day = twoDigits(1 + rng.below(28))
  const hour = twoDigits(rng.below(24))
  const minute = twoDigits(rng.below(60))
  return `2026-${month}-${day}T${hour}:${minute}:${twoDigits(rng.below(60))}Z`
}

function makePage(rng: Rng): string {
  let page = rng.below(5) === 0 ? 'http://' : 'https://'
  page += `${pick(rng, WORDS)}.${pick(rng, DOMAINS)}`
  for (let left = 1 + rng.below(3); left > 0; left--) page += `/${pick(rng, WORDS)}`
  return page
}

function makeUrl(rng: Rng): string {
  const page = makePage(rng)
  const parameters = Array.from({ length: 1 + rng.below(4) }, () => `${pick(rng, WORDS)}=${rng.below(1000)}`)
  return `${page}?${parameters.join('&')}`
}

function makeEmail(rng: Rng): string {
  const first = pick(rng, WORDS)
  const separator = rng.below(2) === 0 ? '.' : '+'
  return `${first}${separator}${pick(rng, WORDS)}@${pick(rng, DOMAINS)}`
}

function makePrice(rng: Rng): string {
  return `${pick(rng, CURRENCIES)} ${rng.below(5000)}.${twoDigits(rng.below(100))}`
}

function makeIp(rng: Rng): string {
  return Array.from({ length: 4 }, () => rng.below(300)).join('.')
}

function makeTag(rng: Rng): string {
  return `#${pick(rng, WORDS)}_${rng.below(20)}`
}

function makeText(rng: Rng): string {
  switch (rng.below(8)) {
    case 0:
      return `GET ${makeUrl(rng)} from ${makeIp(rng)} took ${rng.below(900)} ms`
    case 1:
      return `bid ${makePrice(rng)} for ${makeIp(rng)} ${makeTag(rng)} ${makeTag(rng)}`
    case 2:
      return `mail from ${makeEmail(rng)} to ${makeEmail(rng)} sent`
    case 3:
      return `invoice ${rng.below(100_000)} total ${makePrice(rng)} due ${makeDate(rng)}`
    case 4:
      return `player ${makeIp(rng)} restarted, version 4.${rng.below(20)}.${rng.below(100)} build ${rng.below(10_000)}`
    case 5:
      return `redirect ${makePage(rng)} to ${makeUrl(rng)}`
    case 6:
      return `skipped #${rng.below(100)}, not a price: EUR ${rng.below(500)}, not an address: ${rng.below(1000)}@ or 1.2.3`
    default:
      return `queue has ${rng.below(5000)} entries, ${rng.below(300)} screens are waiting`
  }
}

export function makeLine(rng: Rng): string {
  return `${makeDate(rng)} ${pick(rng, LEVELS)} ${makeText(rng)}\n`
}
