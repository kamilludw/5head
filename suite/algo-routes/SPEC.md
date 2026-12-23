# algo-routes

Plan service tours: a technician leaves from the first screen, visits 250 in one city and returns. Nearest neighbour, then 2-opt and Or-opt.

- **Cities.** `makePool(20_000, 3)`, grouped by city in the order the pool first mentions them; cities with fewer than 300 screens are left out. A screen's place is in whole metres from the first screen of its city: `x = floor((lon - lon0) * 111_320 * cos(lat0) + 0.5)` and `y = floor((lat - lat0) * 111_320 + 0.5)`, with `lat0` in radians for the cosine (`lat0 * 0.017453292519943295`).
- One iteration plans 8 tours from `Rng(i)`. Each draws a city, `below(number of cities)`, and 250 of its screens: on a copy of its list, position `n` swaps with `n + below(size - n)`, for `n` from 0. Stop 0 is where the tour starts and ends.
- **Distances** between all pairs of stops, in one array of integers: `floor(sqrt(dx * dx + dy * dy) + 0.5)`. All gains are therefore exact.
- **Nearest neighbour** from stop 0; of equals the lowest stop.
- **Improvement.** The tour is a list of stops, and the last is followed by the first. Rounds of a 2-opt pass and an Or-opt pass go on until a round finds no gain, or until 120 moves have been made, which about one tour in eight needs. Every pass takes the first gain it sees, and carries on from there on the changed tour.
  - 2-opt: for each position `i` ascending, and each `j` from `i + 2` to the end: replace the legs that leave `i` and `j` by legs between their starts and between their ends, by reversing the stops from `i + 1` to `j`, if that is shorter.
  - Or-opt: for runs of 1, 2 and 3 stops, for each position `i` from 1 where such a run fits: if it is shorter without the run, look at every leg that does not touch it, in order of position, and at each both ways round, as it is first. The run moves to where it adds least, the first of equals, if that is less than was saved. Moving is two reversals, and a third to keep the run as it was.
- Hash, per tour: the length after nearest neighbour, the number of 2-opt and of Or-opt moves, the final length, and the ids of the screens in order.
