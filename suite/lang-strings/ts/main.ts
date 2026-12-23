import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const TEXTS = 5
const LINES = 8000
const CODE_WIDTH = 8
const NAME_WIDTH = 32

const NAME_WORDS = [
  'HARBOUR', 'station', 'mARKET', 'café', 'Straße', 'été', 'garden', 'QUEEN', 'north', 'bRidge', 'Ærø', 'MILL',
  'señora', 'church', 'KÖNIG', 'arcade', 'über', 'terminal', 'EAST', 'øst', 'platform', 'Tower', 'lÅNG', 'exit',
]
const CITIES = ['Barcor', 'Dunel', 'Fengar', 'Holing', 'Jorkir', 'Lunmar', 'Noros', 'Pelquin', 'Rossund', 'Torul', 'Verwick', 'Yarzel']
const REGIONS = ['North', 'East', 'South', 'West', 'Central', 'Coast', 'Hills', 'Islands']
const ASCII_WORDS = [
  'the', 'screen', 'shows', 'new', 'offers', 'every', 'morning', 'and', 'news', 'at', 'night', 'before', 'trains', 'leave',
  'for', 'city', 'centre', 'with', 'fresh', 'coffee', 'near', 'platform', 'open', 'until', 'late', 'weekend', 'tickets',
  'from', 'today', 'only',
]
const LATIN_WORDS = ['café', 'crème', 'brûlée', 'smørrebrød', 'naïve', 'garçon', 'señor', 'für', 'grün', 'größe', 'dès', 'à']
const EMOJI = ['🎉', '🚆', '☕', '🎬', '🍕', '👍🏽']
const TAGS = ['24h', 'indoor', 'outdoor', 'transit', 'premium', 'food', 'night', 'tourist', 'corner', 'roadside']
const REPLACEMENTS = ['big', 'très', 'evening', '🌙', 'x', 'fjord']
const MESSAGE_WORDS = [...ASCII_WORDS, ...LATIN_WORDS]

type Row = { city: string; region: string; code: string; text: string }

function pick(rng: Rng, words: string[]): string {
  return words[rng.below(words.length)]!
}

function makeMessage(rng: Rng): string {
  let message = ''
  for (let left = 10 + rng.below(12); left > 0; left--) {
    const kind = rng.below(12)
    message += pick(rng, kind === 0 ? EMOJI : kind <= 3 ? LATIN_WORDS : ASCII_WORDS)
    message += rng.below(6) === 0 ? '  ' : ' '
  }
  return message.trimEnd()
}

function makeLine(rng: Rng, n: number): string {
  const code = `SCR-${n * 7 + rng.below(7)}`
  const name = Array.from({ length: 2 + rng.below(4) }, () => pick(rng, NAME_WORDS)).join(' ')
  const city = pick(rng, CITIES)
  const place = `${city}, ${pick(rng, REGIONS)}`
  const message = makeMessage(rng)
  const tags = Array.from({ length: rng.below(6) }, () => pick(rng, TAGS)).join(', ')
  return [code, name, place, message, tags]
    .map((field) => {
      const before = ' '.repeat(rng.below(3))
      return before + field + ' '.repeat(rng.below(3))
    })
    .join(';')
}

function makeText(rng: Rng): string {
  return Array.from({ length: LINES }, (_, n) => makeLine(rng, n)).join('\n')
}

/** Only ASCII letters change. */
function titleCase(text: string): string {
  let result = ''
  let startsWord = true
  for (const char of text) {
    if (startsWord && char >= 'a' && char <= 'z') result += char.toUpperCase()
    else if (!startsWord && char >= 'A' && char <= 'Z') result += char.toLowerCase()
    else result += char
    startsWord = char === ' '
  }
  return result
}

/** The limit is in code points. */
function truncate(text: string, limit: number): string {
  let count = 0
  let end = 0
  for (const char of text) {
    if (count === limit) return `${text.slice(0, end)}…`
    count++
    end += char.length
  }
  return text
}

function countOccurrences(text: string, word: string): number {
  let count = 0
  for (let at = text.indexOf(word); at >= 0; at = text.indexOf(word, at + word.length)) count++
  return count
}

function compareText(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

function compareRows(a: Row, b: Row): number {
  return compareText(a.city, b.city) || compareText(a.region, b.region) || compareText(a.code, b.code)
}

function tidyMessage(message: string, word: string, replacement: string, limit: number): string {
  return truncate(message.replaceAll(word, replacement).split(/\s+/).reverse().join(' '), limit)
}

const texts = Array.from({ length: TEXTS }, (_, t) => makeText(new Rng(t + 1)))
const encoder = new TextEncoder()

run((i) => {
  const rng = new Rng(i)
  const text = texts[rng.below(TEXTS)]!
  const word = pick(rng, MESSAGE_WORDS)
  const replacement = pick(rng, REPLACEMENTS)
  const limit = 30 + rng.below(60)

  let messagesWithWord = 0
  const rows = text.split('\n').map((line): Row => {
    const fields = line.split(';').map((field) => field.trim())
    const [rawCode, rawName, place, message, rawTags] = fields as [string, string, string, string, string]
    const code = rawCode.slice(4).padStart(CODE_WIDTH, '0')
    const name = titleCase(rawName).padEnd(NAME_WIDTH)
    const comma = place.indexOf(',')
    const city = place.slice(0, comma)
    const region = place.slice(comma + 1).trim()
    if (message.includes(word)) messagesWithWord++
    const tidied = tidyMessage(message, word, replacement, limit)
    const tags = rawTags.split(',').map((tag) => tag.trim()).join('|')
    return { city, region, code, text: [code, name, tidied, tags].join(';') }
  })
  rows.sort(compareRows)
  const output: string[] = []
  let city = ''
  let region = ''
  for (const row of rows) {
    if (row.city !== city || row.region !== region) {
      city = row.city
      region = row.region
      output.push(`# ${region}/${city}`)
    }
    output.push(row.text)
  }

  const hash = new Hash()
  hash.add(countOccurrences(text, word))
  hash.add(messagesWithWord)
  const bytes = encoder.encode(output.join('\n'))
  if (i % 8 === 7) hash.addBytes(bytes)
  else hash.add(bytes.length)
  return hash.value
})
