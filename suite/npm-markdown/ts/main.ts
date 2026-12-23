import Handlebars from 'handlebars'
import MarkdownIt from 'markdown-it'
import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Article, SITE, formatCents, list, makeArticle, pick } from './articles.ts'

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

const markdown = new MarkdownIt({ linkify: true, typographer: true })
const handlebars = Handlebars.create()
handlebars.registerHelper('money', (cents: number) => `€ ${formatCents(cents)}`)
handlebars.registerHelper('isOver', (spent: number, budget: number) => spent > budget)
handlebars.registerPartial('menu', MENU)
handlebars.registerPartial('comment', COMMENT)
const renderPage = handlebars.compile(PAGE)

const encoder = new TextEncoder()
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
  for (let n = 0; n < 12; n++) {
    const bytes = encoder.encode(render(pick(rng, articles)))
    if (i % 8 === 7) hash.addBytes(bytes)
    else hash.add(bytes.length)
  }
  return hash.value
})
