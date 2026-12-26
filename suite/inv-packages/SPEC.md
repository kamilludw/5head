# inv-packages

Build ready-made packages: for each brief, choose screens that cover the most valuable audience segments for the money.

- Pool: `makePool(5_000, 3)`. A screen's weekly cost is `1 + floor(floorCents * weeklyImpressions / 1000)` cents.
- Segments: 20 per city, 2,400 in all; cities are numbered in the order the pool first mentions them. `Rng(3)` gives each segment its people, `200 + below(5000)`.
- Coverage, per screen from `Rng(id)`: 12 draws of a segment of its own city (`below(20)`), then `24 + below(24)` draws of any segment (`floor(u * u * 2400)`, so the first cities are travelled to most). Duplicates removed, ascending.
- One iteration draws 24 briefs from `Rng(i)`, in this order: `budget` (`(5 + below(60)) * 5_000` cents), `maxPerCity` (`2 + below(8)`), `category` (`below(24)`), `excludedVenue` index (`below(16)`), then for each segment its value, `people * below(4)`.
- Candidates: screens that do not block the category and are not in the excluded venue.
- Lazy greedy (CELF). A max-heap orders candidates by value per cost, compared exactly by cross-multiplication, then by lower id. Pop the best:
  1. drop it for good if it costs more than what is left of the budget, or its city is full;
  2. if its value was computed before the last choice, compute it again and push it back, unless it is now 0. Values only fall as segments get covered, so a fresh value on top beats everything below it;
  3. otherwise choose it, and set the value of its segments to 0.
- The binary heap is written by hand in every language: JavaScript has none, and the point is the same work. In Haskell it is a mutable vector in `ST`. C# and Java have a `PriorityQueue`, but write the heap by hand too, on a list. OCaml has `Pqueue`, and does the same on a `Dynarray`. In Arnie it is a list changed in place, with popping and pushing written out where the list is owned, as a function that returned it would copy it.
- Hash, per brief: the ids chosen, in order; cost; value; segments covered; how often step 2 computed a value.
