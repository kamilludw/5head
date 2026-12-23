# lang-shapes

Virtual calls: 300,000 shapes of eight classes behind one interface (`kind`, `area`, `bounds`, `contains`, `moveBy`), mixed at random in one array, each an object of its own.

- Setup draws the shapes from `Rng(11)`. Each draws its kind (`below(8)`), `x`, `y` (`float() * 4000` each), then its sizes in the order below, where `size` is `4 + float() * 36`.

| kind | shape | sizes | area |
|---|---|---|---|
| 0 | rectangle, `(x, y)` its least corner | width, height: `size` | `w h` |
| 1 | circle around `(x, y)` | radius: `size` | `pi r r` |
| 2 | ellipse around `(x, y)` | radii `rx`, `ry`: `size` | `pi rx ry` |
| 3 | triangle `(x, y)`, `(x + s1, y + s2)`, `(x - s3, y + s4)` | `s1` to `s4`: `size` | half the absolute cross product of two sides |
| 4 | ring around `(x, y)` | outer: `size`; inner: `outer * float()` | `pi (outer^2 - inner^2)` |
| 5 | capsule: everything within `r` of the segment from `(x, y)` to `(x + s1, y + s2)` | `s1`, `s2`: `size`; `r`: `size / 2` | `pi r r + 2 r length` |
| 6 | rounded rectangle, `(x, y)` its least corner | width, height: `size`; corner radius: `float() * min(w, h) / 2` | `w h - (4 - pi) c c` |
| 7 | polygon around `(x, y)` | `n = 5 + below(4)` corners; corner `k` at angle `k / n * 2 pi`, `size` away | half the absolute shoelace sum |

- `bounds` is the least box with sides along the axes, as a new value. `contains` counts the edge as inside, except for the polygon, which uses the even-odd rule: a side from corner `j` to the next corner `i` is crossed if exactly one of them has `y > py` and `px < (xj - xi) * (py - yi) / (yj - yi) + xi`.
- `moveBy` changes the shape. The array lives on, so a round starts from where the last one left the shapes.
- One iteration draws from `Rng(i)`: 64 drifts (`dx`, `dy`: `(float() - 0.5) * 8`), then a window of 2000 by 2000 (left, top: `float() * 2000`).
  1. Shape `j` moves by drift `j % 64`. If its bounds touch the window, it is counted for its kind and its area is added to the kind's.
  2. 200,000 times: a random shape (`below(300_000)`) and a random point in its bounds (`minX + float() * (maxX - minX)`, the same for y). A point that the shape contains is a hit for the shape's kind.
- Hash, per kind: the shapes in the window, their area, the hits.
