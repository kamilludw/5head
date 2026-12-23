# algo-diff

Compare two versions of a document line by line, write the patch, apply it, and check that it gives the new version.

- **Documents.** 8 of 3,000 lines, joined by newlines, document `n` from `Rng(n + 1)`. A line draws `indent = below(4)`, then `kind = below(10)`: 0 is an empty line, 1 is the indent and `}`, the others the indent and `2 + below(6)` words, each `WORDS[below(24)]`, with a space between. An indent is two spaces each. Empty lines and braces repeat all over, so that there are many ways to match them.
- **New version.** Goes over the old lines and draws `fate = below(100)` at each: 0-2 leave the line out; 3-5 write a new line instead; 6-8 write a new line before it; 9 leaves out this line and those after it, `1 + below(20)` in all; 10 writes `1 + below(20)` new lines before it; the rest keep the line.
- **Diff.** Both texts are split at the newlines, and every distinct line gets a number from a hash map, in order of appearance, old version first. Then Myers' greedy algorithm runs on the numbers:
  - Round `d` finds, for each diagonal `k = x - y` from `-d` to `d` in steps of 2, how far `d` edits can get. It comes from diagonal `k + 1` by adding a line if `k` is `-d`, or if `k` is not `d` and `k - 1` got less far than `k + 1`; otherwise from `k - 1` by dropping one. Then it follows equal lines.
  - After each round but the last, the part of the array that the round may have touched, `-d` to `d`, is copied. The way back reads those copies, and joins edits with no equal line between them into one change: a range of old lines and the range of new lines that replaces it.
- **Hunks.** Changes with at most 6 equal lines between them share a hunk. A hunk has up to 3 lines of context at either end. Its lines are kept, dropped or added; in a change the dropped lines come first.
- **Patch text.** The usual unified format without file names: `@@ -12,7 +12,9 @@`, lines counted from 1, then the lines after a space, `-` or `+`. Every line ends with a newline.
- **Apply.** Copies the old lines up to a hunk, checks each kept and dropped line of the hunk against the old version, and takes the kept and added ones. The result, joined by newlines, must equal the new version, or the program stops.
- One iteration takes `Rng(i)` through all 8 documents.
- Hash, per document: the number of edits; per hunk the four numbers of its heading; the length of the patch text in bytes, and when `i % 8 == 7` the bytes themselves.

## Bun's own library

`Bun.diff.createPatch` makes the patch as text, `parsePatch` reads its hunks back, and `applyPatch` applies them, in place of all the code after the documents. Ties between equally short diffs are resolved as above, so with a newline at the end of both versions the patches are the same byte for byte. The documents have none, and there Bun does as `diff` and `git` do:

- The patch marks such a last line with `\ No newline at end of file`.
- A line includes its newline. If a last line stays but is no longer the last, or becomes the last, it is dropped and added again. An empty last line does not count as a line. This changed the number of edits, by up to 2, in 31 of 200 comparisons.

The heading's line numbers go into the hash as they are in the patch, from 1.
