# ssp-xml

An ad server's XML responses, in the manner of VAST: write them, parse them, follow the wrappers to the ad and pick the file a screen can play.

## Work

`makePool(2000, 5)` is the setup. One iteration writes the documents of 1000 chains, drawn from `Rng(i)`, into a hash map from URL to text, then resolves every chain. A chain has some wrappers, each naming the URL of the next document, and an inline ad at the end.

Draws for chain `n` (from 0), in this order:

1. The screen, `below(2000)`, and the bit rate it can take, `4000 + below(8000)`.
2. The number of wrappers, `below(4)`; then, if `below(50) == 0`, 7 instead.
3. `below(40)`, what is wrong with the last document: 0 the server does not have it; 1 it holds no ad; 2 it stops before its last `</Creative>`; 3 its first `</AdSystem>` is misspelt `</AdSytem>`; 4 its first `<AdSystem>` is followed by `&nbsp;`; 5 its first `bitrate="` is followed by `x`; otherwise nothing.
4. For each document, `d` from 0: the ad server's name (`below(4)`); `below(2)` error URLs; `1 + below(3)` impression URLs; one tracking URL for each of the five events. A wrapper then draws whether more wrappers may follow (`below(20) != 0`). An inline ad draws its title (`below(8)`), advertiser (`below(6)`), price (`50 + below(5000)` cents), length (10, 15, 20 or 30 s by `below(4)`), its click-through URL, and `6 + below(8)` media files. A file draws its type (`below(4)`: 0 and 1 `video/mp4`, 2 `video/webm`, 3 `image/jpeg`), whether it streams (`below(5) == 0`), its size (`below(8)`) and bit rate (`500 + below(100) * 100`).
5. How the document is written: URLs as CDATA (`below(2) == 0`) or escaped; characters beyond ASCII as references (`below(2) == 0`) or as they are.

URLs: `https://track.example/<kind>?ad=<n>-<d>&r=<next() in hexadecimal>`; an error URL ends in `&code=[ERRORCODE]`. A document is at `https://ads.example/v?chain=<n>&hop=<d>&t=<i>`, a file at `https://cdn.example/<n>/<k>?w=<width>&h=<height>`.

## Writer

Two spaces of indentation per level, one element per line. Text and attributes escape `&`, `<`, `>`, `"` and `'` by name; as references, code points up to 255 are decimal, others upper-case hexadecimal. An inline ad ends with a block of unknown elements, with comments, single quotes and an element that closes itself, which the reader must skip.

## Reader

A pull parser over the text: `next` gives a start tag with its attributes, an end tag, a text or the end. Comments and processing instructions are passed over, CDATA is text as it stands, an element that closes itself gives a start and an end. On top of it, `nextChild` gives the next child element of the open one or its end, `readText` the trimmed text up to the end, `skip` goes to the end. An `Ad` is built from these; elements it does not know are skipped.

Faults, in the order of their numbers from 0: `unterminated` (the text ends inside something), `mismatch` (an end tag for another element), `entity` (unknown), `syntax`, `value` (an attribute that is missing, a number, price or length that is none).

## Resolving

- At most 5 wrappers are followed. Outcomes, from 0: `ok`; `missing` (no such URL, code 301); `malformed` (100); `empty` (no ad, 303); `refused` (a wrapper after one that allows no more, 302); `tooDeep` (302); `noMedia` (403).
- Impression, tracking and error URLs add up along the chain. If it fails, the error URLs get the code in place of `[ERRORCODE]`.
- The file: `video/mp4`, not streaming, within the bit rate, upright or not (`height > width`) as the screen is. The least `|width - screen width| + |height - screen height|` wins, then the highest bit rate, then the first.
- Hash, per chain: the outcome, the documents read, the fault's number + 1 (0 if none); the number of impressions and each URL; the number of trackings, each event and URL. If it failed, the number of error URLs and each. Else the server's name, title, advertiser, price, length, click-through URL and the file's URL and bit rate.

## Bun's own library

`Bun.XML.stringify` writes a document from a tree of nodes, and `Bun.XML.parse` reads one into an object by element name, in place of the writer and the pull parser. What the program finds out about each chain is the same, but for the kind of fault:

- Bun reports a document that is not well-formed as a `SyntaxError`, with only a message to say what is wrong. All of these are `syntax` here. The program finds the `value` faults itself, as before.
- Bun writes a document in one way: URLs escaped, not as CDATA, and characters beyond ASCII as they are. The two draws of step 5 are made and not used. In text it escapes only `&`, `<` and `>`.
