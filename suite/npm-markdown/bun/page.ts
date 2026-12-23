import { escapeHTML, markdown } from 'bun'
import { type Article, type Booking, type Comment, SITE, formatCents } from '../ts/articles.ts'

/** The original's settings: bare addresses become links, and HTML in the text stays text. */
const OPTIONS: markdown.Options = { autolinks: true, noHtmlBlocks: true, noHtmlSpans: true }

function menu(): string {
  const links = SITE.links.map(
    ({ path, label, external }) => `<a href="${escapeHTML(SITE.url)}/${escapeHTML(path)}"${external ? ' rel="noopener"' : ''}>${escapeHTML(label)}</a>`,
  )
  return `<nav>${links.join('')}</nav>`
}

function bookingRow({ campaign, budgetCents, spentCents, venues }: Booking, index: number): string {
  return `  <tr class="${spentCents > budgetCents ? 'over' : index}">
    <td>${escapeHTML(campaign)}</td><td>€ ${formatCents(budgetCents)}</td><td>€ ${formatCents(spentCents)}</td>
    <td>${venues.map((venue) => escapeHTML(venue)).join(', ')}</td>
    <td><a href="${escapeHTML(SITE.url)}/campaigns/${escapeHTML(campaign)}">${escapeHTML(SITE.name)}</a></td>
  </tr>
`
}

function commentSection({ author, text, likes }: Comment, index: number): string {
  return `<section id="c${index}"><b>${escapeHTML(author)}</b> ${markdown.html(text, OPTIONS)}${likes > 0 ? ` <i>${likes} likes</i>` : ''}</section>`
}

export function renderPage({ title, author, tags, day, bookings, comments, markdown: body }: Article): string {
  return `<!doctype html>
<html lang="en">
<head><title>${escapeHTML(title)} | ${escapeHTML(SITE.name)}</title></head>
<body>
${menu()}<article>
  <h1>${escapeHTML(title)}</h1>
  <p class="meta">${escapeHTML(author.name)}${author.role === null ? '' : `, ${escapeHTML(author.role)}`}, day ${day}</p>
  <ul class="tags">${tags.length > 0 ? tags.map((tag) => `<li>${escapeHTML(tag)}</li>`).join('') : '<li>none</li>'}</ul>
  ${markdown.html(body, OPTIONS)}
</article>
<table>
${bookings.map(bookingRow).join('')}</table>
${comments.map(commentSection).join('')}</body>
</html>
`
}
