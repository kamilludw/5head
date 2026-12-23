import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { makeLine } from './log.ts'

const LOG_LINES = 40_000
const LINES = 13_000

const DATE = /([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z/g
const URL_WITH_QUERY = /(https?):\/\/([a-z0-9.-]+)(\/[a-z0-9/_-]*)\?([a-z0-9=&_-]+)/g
const EMAIL = /([a-z0-9._+-]+)@([a-z0-9-]+(?:\.[a-z0-9-]+)+)/g
const PRICE = /(EUR|GBP|SEK) ([0-9]+)\.([0-9]{2})/g
const IP = /\b([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\b/g
const TAG = /#([a-z][a-z0-9_]*)/g

type HostUse = { matches: number; parameters: number; pathBytes: number }
type Spend = { matches: number; cents: number }

function countOne(counts: Map<string, number>, key: string): void {
  counts.set(key, (counts.get(key) ?? 0) + 1)
}

function sortedEntries<T>(map: Map<string, T>): [string, T][] {
  return [...map].sort(([a], [b]) => (a < b ? -1 : 1))
}

function hashCounts(hash: Hash, counts: Map<string, number>): void {
  for (const [key, count] of sortedEntries(counts)) {
    hash.addString(key)
    hash.add(count)
  }
}

function scanDates(hash: Hash, text: string): void {
  const months = new Array<number>(12).fill(0)
  let seconds = 0
  for (const [, , month, , hour, minute, second] of text.matchAll(DATE)) {
    months[Number(month) - 1]!++
    seconds += Number(hour) * 3600 + Number(minute) * 60 + Number(second)
  }
  for (const count of months) hash.add(count)
  hash.add(seconds)
}

function scanUrls(hash: Hash, text: string): void {
  const hosts = new Map<string, HostUse>()
  let secure = 0
  for (const [, scheme, host, path, query] of text.matchAll(URL_WITH_QUERY)) {
    if (scheme === 'https') secure++
    let use = hosts.get(host!)
    if (use === undefined) {
      use = { matches: 0, parameters: 0, pathBytes: 0 }
      hosts.set(host!, use)
    }
    use.matches++
    use.parameters += query!.split('&').length
    use.pathBytes += path!.length
  }
  for (const [host, { matches, parameters, pathBytes }] of sortedEntries(hosts)) {
    hash.addString(host)
    for (const n of [matches, parameters, pathBytes]) hash.add(n)
  }
  hash.add(secure)
}

function scanEmails(hash: Hash, text: string): void {
  const domains = new Map<string, number>()
  let nameBytes = 0
  for (const [, name, domain] of text.matchAll(EMAIL)) {
    countOne(domains, domain!)
    nameBytes += name!.length
  }
  hashCounts(hash, domains)
  hash.add(nameBytes)
}

function scanPrices(hash: Hash, text: string): void {
  const currencies = new Map<string, Spend>()
  for (const [, currency, whole, cents] of text.matchAll(PRICE)) {
    let spend = currencies.get(currency!)
    if (spend === undefined) {
      spend = { matches: 0, cents: 0 }
      currencies.set(currency!, spend)
    }
    spend.matches++
    spend.cents += Number(whole) * 100 + Number(cents)
  }
  for (const [currency, { matches, cents }] of sortedEntries(currencies)) {
    hash.addString(currency)
    hash.add(matches)
    hash.add(cents)
  }
}

function scanIps(hash: Hash, text: string): void {
  let bad = 0
  for (const [, ...groups] of text.matchAll(IP)) {
    const numbers = groups.map(Number)
    if (numbers.some((n) => n > 255)) bad++
    else hash.add(numbers.reduce((address, n) => address * 256 + n, 0))
  }
  hash.add(bad)
}

function scanTags(hash: Hash, text: string): void {
  const tags = new Map<string, number>()
  for (const [, tag] of text.matchAll(TAG)) countOne(tags, tag!)
  hashCounts(hash, tags)
}

const rng = new Rng(1)
const lines = Array.from({ length: LOG_LINES }, () => makeLine(rng))
const log = lines.join('')
const starts = [0]
for (const line of lines) starts.push(starts.at(-1)! + line.length)
const encoder = new TextEncoder()

run((i) => {
  const first = new Rng(i).below(LOG_LINES - LINES + 1)
  const text = log.slice(starts[first], starts[first + LINES])
  const hash = new Hash()
  scanDates(hash, text)
  scanUrls(hash, text)
  scanEmails(hash, text)
  scanPrices(hash, text)
  scanIps(hash, text)
  scanTags(hash, text)
  const masked = encoder.encode(text.replace(EMAIL, '***@$2'))
  if (i % 8 === 7) hash.addBytes(masked)
  else hash.add(masked.length)
  return hash.value
})
