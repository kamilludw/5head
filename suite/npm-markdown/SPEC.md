# npm-markdown

Untyped code from npm: `markdown-it` turns Markdown into HTML, `handlebars` puts it into a page. TypeScript only.

- Setup: 200 articles from `Rng(1)`. An article has a title, an author, tags, a day, 3 to 5 Markdown sections, 120 bookings and 8 comments. A section has a heading and 4 to 7 blocks, drawn from paragraphs with emphasis, links, code and bare addresses, nested lists, numbered lists, tables, code blocks and quotes. Then the `markdown-it` instance (`linkify` and `typographer` on) and the Handlebars template with its helpers and partials.
- One iteration draws 12 articles from `Rng(i)`. It renders the Markdown of each article and of its comments, and then the page.
- Hash: the number of UTF-8 bytes of every page, and the bytes themselves when `i % 8 == 7`.

Where the work goes: Handlebars turns a template into JavaScript source on its first use and loads it with `Function`, so every page after that runs generated code. It walks the template, looks up properties and calls helpers and the escaping function, which are ordinary code. `bun compile` has no compiler in the executable and interprets the generated part. `markdown-it` generates no code.

## Bun's own library

`Bun.markdown.html` in place of `markdown-it`, with bare addresses as links and raw HTML as text, which is what the original's settings mean. In place of Handlebars, functions of typed articles that return template literals, with `Bun.escapeHTML` around every text.

The page around the Markdown is the same byte for byte. In the Markdown:

- Bun has no `typographer`: `"moves" --` keeps its straight quotes and hyphens.
- Bun has no counterpart of `renderInline`, so a comment is a paragraph (`<p>`).
- An address with an apostrophe in it, such as `https://example.com/doesn't/7`, does not become a link.
- A table cell has `align="right"` where `markdown-it` writes `style="text-align:right"`.

Headings, links, tables, lists and code are the same otherwise. One loss does not show here: `markdown-it` refuses links to `javascript:`, and Bun does not.
