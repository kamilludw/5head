# dyn-raster

A software rasteriser: draw a creative at 1280×720, shrink it to the player's 800×450, checksum it as PNG would.

A canvas is a buffer of RGBA bytes, row by row. All pixel arithmetic is on integers; `>>` is arithmetic. The background is opaque, so alpha stays 255.

- **Blend** a channel: `x = over * a + under * (255 - a) + 128`, then `(x + (x >> 8)) >> 8`.
- **Gradient** along `(dx, dy)`: `length = width * dx + height * dy`; steps are `floor((dx << 24) / length)` and the same for `dy`; `t = (x * stepX + y * stepY) >> 8`; channel `from + ((to - from) * t >> 16)`.
- **Rounded rectangle**: one span per row. In a corner, the span starts at the first pixel whose centre is inside the circle: `ceil(r - sqrt(4r² - d²) / 2 - 0.5)`, with `d` twice the distance from the row's centre to the circle's. A circle is a square with half its side as radius. Everything is clipped to the canvas.
- **Text**: a 5×7 bitmap font at an integer scale, 6 columns per character; an unknown character is a `?`.
- **Drop shadow**: a coverage mask of the rounded rectangle with a margin of `2 * blur`; twice, box blur its rows and then its columns with radius `blur` (running sums, 0 outside, `(sum * floor(65536 / (2 * blur + 1)) + 32768) >> 16`); blend the colour with alpha `coverage * a / 255`, rounded as in a blend.
- **Shrink**: bilinear at pixel centres with 16.16 source positions and 8-bit weights, `(… + 32768) >> 16`.
- **Checksums**: the image as PNG scanlines (a filter byte 0, then the row's pixels), over which run Adler-32, reduced after every scanline, and CRC-32 with a table of 256 entries.

One iteration draws the scene of `makeScene` from `Rng(i)`, with texts from `makePool(1000, 1)`: gradient, 16 translucent circles, a headline with a hard shadow, three product cards (drop shadow, card, texts, round badge) and a footer. Hash: the two checksums.

## Bun's own library

`Bun.hash.adler32` and `Bun.hash.crc32` in place of the loops and the table written by hand. The result is the same. `Bun.Image` is no help with the shrinking: it takes an encoded image and gives back an encoded one, never pixels, and its bilinear filter gives other values.
