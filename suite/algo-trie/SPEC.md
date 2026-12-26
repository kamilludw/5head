# algo-trie

Autocomplete: the ten best names for a prefix, and the names one typo away, from an index of 100,000 names and a small one of today's.

- **Names.** Drawn as: `3 + below(2)` syllables joined, `SYLLABLES[below(24)]`; then, unless `below(4) == 0`, a space and a number, `1 + below(99)`; then the weight, `floor(u * u * u * 1_000_000)` with `u = float()`. All ASCII. Ids count up from 0; the 100,000 names of the index come from `Rng(1)`. Some texts occur more than once.
- **Rank.** Higher weight first, then lower id. No two names are equal in it.
- **Trie.** Every node is an object with a hash map from letter to child, the name that ends there, and the best name at or below it. Inserting a name walks down its letters, makes the nodes that are missing, and puts the name wherever it ranks above what is there. Of names with the same text only the best stays.
- **Suggest.** Walk down the prefix, then best first: a heap holds nodes, ranked by the best name below them, and names. Pop the best. A node gives way to its children and to the name that ends there; a name is the next suggestion. Every name in the heap is there once, so neither the suggestions nor the nodes visited depend on the order of a hash map. The heap is written by hand in every language, because JavaScript has none.
  Haskell's is written by hand as well: a pairing heap, which is immutable.
  So is Arnie's, whose types can't contain themselves: its nodes are in one list and know their children by place.
- **Lookup.** All names whose text is the query, or one letter added, dropped or replaced away from it. Walk down the query, and from each node on the way try each single edit at that place, followed by the rest of the query unchanged: skip the query's letter; for each child, take its letter as one the query lacks; for each child with another letter than the query's, take it instead. A name found twice counts once. Ranked.
- One iteration, from `Rng(i + 2)`: draw 2,000 names of today, with ids from 100,000, and build a trie of them. Then 1,000 suggestions and 4,000 lookups. Both ask the index and today's trie and merge the answers by rank; suggestions keep ten.
  - A query starts from the text of a name, drawn as `below(8) == 0` for one of today's (`below(2_000)`), otherwise one of the index (`below(100_000)`).
  - A prefix is its first `1 + below(6)` letters.
  - A lookup makes one mistake in it, or two if then `below(4) == 0`. A mistake draws a position, `below(length)`, and a kind, `below(3)`: 0 drops the letter there, 1 replaces it, 2 puts one in front of it; 1 and 2 draw the letter, `below(26)` from `a`.
- Hash: per suggestion and per lookup the number of names and their ids in order.
