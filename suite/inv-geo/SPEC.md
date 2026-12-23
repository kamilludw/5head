# inv-geo

Proximity search over 100,000 screens: everything within a radius, and the k nearest, on a uniform grid.

- Setup: `makePool(100_000, 3)`; every screen becomes a point with its position on the unit sphere, `(cos lat cos lon, cos lat sin lon, sin lat)`. That does not change from day to day, so it is not part of an iteration.
- The grid covers latitude 36 to 66 and longitude -10 to 30 in cells of 0.05 degrees (600 x 800), as two integer arrays: where each cell's points start, and the points in cell order (a stable counting sort). An iteration builds it once, because what is searchable changes with every campaign: only screens with `floorCents <= maxFloor` go in.
- One iteration draws from `Rng(i)`: `maxFloor` (`800 + below(1200)`), then 4,000 searches. A search draws whether it is remote (`below(8) == 0`), its centre (remote: latitude `36 + float() * 30`, longitude `-10 + float() * 40`; otherwise near screen `below(100_000)`: latitude, then longitude, each plus `(float() - 0.5) * 0.1`), `km` (`0.5 + float() * 4.5`) and `k` (`5 + below(16)`). It asks for the screens within `km` and for the `k` nearest.
- Distance: the squared chord between unit vectors, which grows with the great-circle distance. The limit for a radius is `(2 sin(km / 2R))^2`, R = 6371.0088. A chord becomes kilometres again as `2R (c + c^3/6 + 3c^5/40)` with `c` half the chord, the start of the arcsine's series: good to a millimetre up to 700 km.
- Both queries visit rings of cells around the centre's cell: ring `r` has the cells `r` rows or columns away, whichever is more. A point in ring `r` or beyond is at least `g = (r - 1) * 0.05` degrees away in latitude or in longitude, so its chord is at least `cos(lat) * sin(g)`. A query stops at the first ring for which that exceeds the radius, or the distance of the k-th nearest so far.
- The nearest are kept in a sorted list of at most `k`, by distance, then id.
- Hash, per search: the number of screens within the radius, the sum of their weekly impressions, the sum of their distances in km (in the order visited); then id and km of each of the nearest.
