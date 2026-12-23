import type { Rng } from '../../lib/ts/bench.ts'

export type Booking = { campaign: string; budgetCents: number; spentCents: number; venues: string[] }
export type Comment = { author: string; text: string; likes: number }
export type Article = {
  title: string
  author: { name: string; role: string | null }
  tags: string[]
  day: number
  markdown: string
  bookings: Booking[]
  comments: Comment[]
}

const WORDS = ['screen', 'campaign', 'the', 'a', 'budget', 'and', 'of', 'network', 'plays', 'every', 'morning', 'city', 'station', 'rather', 'than', 'audience', 'moves', 'quickly', 'with', 'creative', 'in', 'to', 'floor', 'price', 'weather', 'signal', 'is', 'shown', 'again', 'between', 'loops', "doesn't"]
const NAMES = ['Ada Byron', 'Lin Chen', 'Omar Haddad', 'Freja Holm', "Niamh O'Shea", 'Jan & Co']
const VENUES = ['airport', 'cinema', 'gym', 'mall', 'metro', 'pub', 'retail', 'street']

export function pick<T>(rng: Rng, from: T[]): T {
  return from[rng.below(from.length)]!
}

export function list<T>(length: number, make: (index: number) => T): T[] {
  return Array.from({ length }, (_, index) => make(index))
}

function sentence(rng: Rng): string {
  const words = list(6 + rng.below(12), () => {
    const word = pick(rng, WORDS)
    switch (rng.below(24)) {
      case 0:
        return `**${word} ${pick(rng, WORDS)}**`
      case 1:
        return `*${word}*`
      case 2:
        return `\`${word}_${rng.below(100)}\``
      case 3:
        return `[${word}](https://example.com/${word}?page=${rng.below(50)} "${word}")`
      case 4:
        return `https://example.com/${word}/${rng.below(1000)}`
      case 5:
        return `"${word}" --`
      default:
        return word
    }
  })
  return `${words.join(' ')}.`
}

function paragraph(rng: Rng): string {
  return list(2 + rng.below(4), () => sentence(rng)).join('\n')
}

function block(rng: Rng): string {
  switch (rng.below(8)) {
    case 0:
      return list(3 + rng.below(4), () => `- ${sentence(rng)}\n  - ${sentence(rng)}\n  - ${pick(rng, WORDS)}`).join('\n')
    case 1:
      return list(3 + rng.below(5), (i) => `${i + 1}. ${sentence(rng)}`).join('\n')
    case 2: {
      const rows = list(4 + rng.below(6), () => `| ${pick(rng, WORDS)} | ${rng.below(10_000)} | *${pick(rng, WORDS)}* |`)
      return ['| Name | Plays | Note |', '|:-----|------:|------|', ...rows].join('\n')
    }
    case 3: {
      const lines = list(3 + rng.below(8), () => `  if (${pick(rng, WORDS)} < ${rng.below(100)}) return "${pick(rng, WORDS)}" && true`)
      return ['```js', 'function decide() {', ...lines, '}', '```'].join('\n')
    }
    case 4:
      return `> ${sentence(rng)}\n>\n> ${sentence(rng)}`
    default:
      return paragraph(rng)
  }
}

export function makeArticle(rng: Rng): Article {
  const sections = list(3 + rng.below(3), (i) => {
    const heading = `${i === 0 ? '#' : '##'} ${pick(rng, WORDS)} ${pick(rng, WORDS)} ${i + 1}`
    return [heading, ...list(4 + rng.below(4), () => block(rng))].join('\n\n')
  })
  return {
    title: `${pick(rng, WORDS)} <${pick(rng, WORDS)}> & ${pick(rng, WORDS)}`,
    author: { name: pick(rng, NAMES), role: rng.below(2) === 0 ? 'editor' : null },
    tags: list(rng.below(5), () => pick(rng, WORDS)),
    day: rng.below(365),
    markdown: sections.join('\n\n'),
    bookings: list(120, (i) => ({
      campaign: `${pick(rng, WORDS)}-${i}`,
      budgetCents: 10_000 + rng.below(5_000_000),
      spentCents: rng.below(4_000_000),
      venues: list(1 + rng.below(4), () => pick(rng, VENUES)),
    })),
    comments: list(8, () => ({ author: pick(rng, NAMES), text: sentence(rng), likes: rng.below(20) })),
  }
}

export const SITE = {
  name: 'Screens & Streets',
  url: 'https://example.com',
  links: [
    { path: 'news', label: 'News', external: false },
    { path: 'rates', label: 'Rates & terms', external: false },
    { path: 'status', label: 'Status', external: true },
  ],
}

export function formatCents(cents: number): string {
  return `${Math.floor(cents / 100)}.${String(cents % 100).padStart(2, '0')}`
}
