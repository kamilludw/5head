# npm-markdown

Untyped code from npm: `markdown-it` turns Markdown into HTML, `handlebars` puts it into a page. TypeScript only.

- Setup: 200 articles from `Rng(1)`. An article has a title, an author, tags, a day, 3 to 5 Markdown sections, 120 bookings and 8 comments. A section has a heading and 4 to 7 blocks, drawn from paragraphs with emphasis, links, code and bare addresses, nested lists, numbered lists, tables, code blocks and quotes. Then the `markdown-it` instance (`linkify` and `typographer` on) and the Handlebars template with its helpers and partials.
- One iteration draws 12 articles from `Rng(i)`. It renders the Markdown of each article and of its comments, and then the page.
- Hash: every page, in full.

Where the work goes: Handlebars turns a template into JavaScript source on its first use and loads it with `Function`, so every page after that runs generated code. It walks the template, looks up properties and calls helpers and the escaping function, which are ordinary code. `bun compile` has no compiler in the executable and interprets the generated part. `markdown-it` generates no code.
