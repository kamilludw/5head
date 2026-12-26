# mem-search

A full-text index that lives in memory: documents come and go, and queries want the ten best matches.

- Words: 20,000, each `2 + below(3)` syllables joined, from `Rng(1)`. Some come out the same.
- `makeText(rng, count)`: `count` words, each number `floor(u * u * u * 20,000)` with `u = float()`, so low numbers are common. `below(8) === 0` gives it a capital first letter. A separator, `SEPARATORS[below(16)]`, goes between two words: 13 spaces, `, `, `. ` and `-`.
- Texts: 30,000 from `Rng(2)`, each with `20 + below(80)` words. Document `d` has text `d % 30,000`.
- Tokens: lower-case the text, then take the runs of ASCII letters and digits.
- Index: a hash map from term to its postings `{ doc, count }`, sorted by document because new documents always have the highest number, and a hash map from document to its number of tokens. Removing a document tokenises its text again, finds each posting by binary search and takes it out of the list; a list that becomes empty goes too. Haskell's index is immutable: the postings of a term are an `IntMap` from document to count, and the ten best a `Set`. In Arnie the postings of all terms are in one list, each with room to grow, because a list inside a map can't change in place; the maps by document are hash tables by hand.
- Search: BM25 with `k1 = 1.2` and `b = 0.75`. Going over the distinct query terms in order, `idf = ln(1 + (N - df + 0.5) / (df + 0.5))`, and each posting adds `idf * (count * (k1 + 1)) / (count + k1 * (1 - b + b * length / average))` to its document's score in a hash map. A heap of at most ten keeps the best: higher score first, then lower document number.
- Setup: index documents 0 to 19,999.
- One iteration, from `Rng(i + 10)`: 100 times, replace the document in slot `below(20,000)` by the next new one; then run 60 queries, each `makeText(rng, 3)`.
- Hash: per query the number of results, then the document and score of each; at the end the number of terms and the total length.

## Bun's own library

`bun:sqlite`, in memory, with an FTS5 table in place of the index, the ranking and the heap.

- The table is contentless (`content=''`, `contentless_delete=1`): the texts are in an array already, so it holds only the index. The tokeniser `ascii` gives the same tokens. The 100 replacements are one transaction, each a `DELETE` and an `INSERT` with the document number as `rowid`.
- A query is its distinct terms, quoted and joined with `OR`, ordered by `bm25` and then by document number, ten at most.
- The number of terms and the total length are not in the hash. The index above has them at hand; FTS5 would go through all of its index to count them, a quarter of the time, for nothing but the checksum. Counted once, they were the same.
- The scores are FTS5's own, and so is the checksum. `k1` and `b` are the same, but `idf = ln((N - df + 0.5) / (df + 0.5))`, without the `1 +`, and at least 0.000001; and a better score is a lower one, below zero. In 720 queries 97% of the documents among the ten best were the same.
