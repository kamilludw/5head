import Handlebars from 'handlebars'
import MarkdownIt from 'markdown-it'
import { Hash, Rng, run } from '../../lib/ts/bench.ts'

type Booking = { campaign: string; budgetCents: number; spentCents: number; venues: string[] }
type Comment = { author: string; text: string; likes: number }
type Article = {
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

function pick<T>(rng: Rng, from: T[]): T {
  return from[rng.below(from.length)]!
}

function list<T>(length: number, make: (index: number) => T): T[] {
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

function makeArticle(rng: Rng): Article {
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

const PAGE = `<!doctype html>
<html lang="en">
<head><title>{{title}} | {{site.name}}</title></head>
<body>
{{> menu site}}
<article>
  <h1>{{title}}</h1>
  <p class="meta">{{author.name}}{{#if author.role}}, {{author.role}}{{/if}}, day {{day}}</p>
  <ul class="tags">{{#each tags}}<li>{{this}}</li>{{else}}<li>none</li>{{/each}}</ul>
  {{{body}}}
</article>
<table>
  {{#each bookings}}
  <tr class="{{#if (isOver spentCents budgetCents)}}over{{else}}{{@index}}{{/if}}">
    <td>{{campaign}}</td><td>{{money budgetCents}}</td><td>{{money spentCents}}</td>
    <td>{{#each venues}}{{this}}{{#unless @last}}, {{/unless}}{{/each}}</td>
    <td><a href="{{@root.site.url}}/campaigns/{{campaign}}">{{@root.site.name}}</a></td>
  </tr>
  {{/each}}
</table>
{{#each comments}}
{{> comment number=@index}}
{{/each}}
</body>
</html>
`
const MENU = `<nav>{{#each links}}<a href="{{../url}}/{{path}}"{{#if external}} rel="noopener"{{/if}}>{{label}}</a>{{/each}}</nav>`
const COMMENT = `<section id="c{{number}}"><b>{{author}}</b> {{{html}}}{{#if likes}} <i>{{likes}} likes</i>{{/if}}</section>`

const SITE = {
  name: 'Screens & Streets',
  url: 'https://example.com',
  links: [
    { path: 'news', label: 'News', external: false },
    { path: 'rates', label: 'Rates & terms', external: false },
    { path: 'status', label: 'Status', external: true },
  ],
}

function formatCents(cents: number): string {
  return `${Math.floor(cents / 100)}.${String(cents % 100).padStart(2, '0')}`
}

const markdown = new MarkdownIt({ linkify: true, typographer: true })
const handlebars = Handlebars.create()
handlebars.registerHelper('money', (cents: number) => `€ ${formatCents(cents)}`)
handlebars.registerHelper('isOver', (spent: number, budget: number) => spent > budget)
handlebars.registerPartial('menu', MENU)
handlebars.registerPartial('comment', COMMENT)
const renderPage = handlebars.compile(PAGE)

const setup = new Rng(1)
const articles = list(200, () => makeArticle(setup))

function render(article: Article): string {
  return renderPage({
    ...article,
    site: SITE,
    body: markdown.render(article.markdown),
    comments: article.comments.map((comment) => ({ ...comment, html: markdown.renderInline(comment.text) })),
  })
}

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < 12; n++) hash.addString(render(pick(rng, articles)))
  return hash.value
})
