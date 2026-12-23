# mem-search

A full-text index that lives in memory: documents come and go, and queries want the ten best matches.

- Words: 20,000, each `2 + below(3)` syllables joined, from `Rng(1)`. Some come out the same.
- `makeText(rng, count)`: `count` words, each number `floor(u * u * u * 20,000)` with `u = float()`, so low numbers are common. `below(8) === 0` gives it a capital first letter. A separator, `SEPARATORS[below(16)]`, goes between two words: 13 spaces, `, `, `. ` and `-`.
- Texts: 30,000 from `Rng(2)`, each with `20 + below(80)` words. Document `d` has text `d % 30,000`.
- Tokens: lower-case the text, then take the runs of ASCII letters and digits.
- Index: a hash map from term to its postings `{ doc, count }`, sorted by document because new documents always have the highest number, and a hash map from document to its number of tokens. Removing a document tokenises its text again, finds each posting by binary search and takes it out of the list; a list that becomes empty goes too.
- Search: BM25 with `k1 = 1.2` and `b = 0.75`. Going over the distinct query terms in order, `idf = ln(1 + (N - df + 0.5) / (df + 0.5))`, and each posting adds `idf * (count * (k1 + 1)) / (count + k1 * (1 - b + b * length / average))` to its document's score in a hash map. A heap of at most ten keeps the best: higher score first, then lower document number.
- Setup: index documents 0 to 19,999.
- One iteration, from `Rng(i + 10)`: 100 times, replace the document in slot `below(20,000)` by the next new one; then run 60 queries, each `makeText(rng, 3)`.
- Hash: per query the number of results, then the document and score of each; at the end the number of terms and the total length.
