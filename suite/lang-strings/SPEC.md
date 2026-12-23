# lang-strings

Ordinary string work: a messy text export of screens becomes a tidy one. Split, trim, slice, replace, title case, reverse, truncate, pad, compare, count and join, with the string functions each language has.

- Setup: 5 texts of 8,000 lines, about 1.4 MB each in UTF-8, text `t` from `Rng(t + 1)`. A line has five fields with `;` between them: code, name, place, message, tags. The word lists are in the sources; they mix ASCII with Latin-1, and the messages have some emoji.
- Draws per line `n`, from 0: the number of the code `n * 7 + below(7)`; the number of name words `2 + below(4)`, then each word; the city, the region; the number of message words `10 + below(12)`, then per word `below(12)` (0: an emoji, 1 to 3: a Latin-1 word, otherwise an ASCII word), the word itself, and `below(6)` (0: two spaces follow it, otherwise one); the number of tags `below(6)`, then each tag. Then each field draws `below(3)` spaces to stand before it and `below(3)` to stand after it.
- The code is `SCR-` and the number, the place is `city, region`, the tags are joined with `, `. A message ends without a space of its own.
- One iteration draws from `Rng(i)`: the text (`below(5)`), the word to replace (from the ASCII and Latin-1 message words together), its replacement and `limit = 30 + below(60)`. For every line:
  1. split at `;` and trim the fields;
  2. code: without its first four characters, padded on the left with `0` to 8;
  3. name: in title case, padded on the right with spaces to 32 code points. Title case makes the first character of each word upper case and the others lower case, but changes ASCII letters only. Names have no code point beyond U+FFFF, so padding by UTF-16 unit is the same;
  4. place: cut at the comma into city and region, the region trimmed;
  5. message: replace every occurrence of the word, also inside longer words; split at runs of spaces, reverse the words, join them with one space; if that has more than `limit` code points, keep the first `limit` and add `…`;
  6. tags: split at `,`, trim, join with `|`;
  7. the row is the code, name, message and tags, joined with `;`.
- The rows are sorted by city, region and code (all ASCII, the code is unique). The output has a heading `# region/city` before the first row of each place, found by comparing each row with the one before it, and joins all lines with line feeds.
- Hash: how often the word occurs in the whole text (not overlapping) and how many messages contain it, then the output encoded as UTF-8: its number of bytes; when `i % 8 == 7`, every byte and then their number.
