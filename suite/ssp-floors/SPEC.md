# ssp-floors

Learn the best floor price per segment from past auctions, then replay the next day with it. The winner pays the second bid or the floor, whichever is more.

## Setup

28 days of 10,000 auctions, all from `Rng(91)`. First the worth of each country (`80 + below(240)` cents), of each venue (`0.5 + float()`) and of each of six hour blocks (`0.6 + float() * 0.8`). Then per auction, day by day:

1. country `floor(u * u * 12)` and venue `floor(u * u * 16)`, each with a `u = float()` of its own, and block `below(6)`;
2. the floor it had: `30 + below(100)` cents;
3. `below(7)` bidders. Their worth is `country * venue * block * (1 + 0.01 * day)`; each bids `floor(worth * exp(z))` cents with `z = (a + b + c + d - 2) * 0.9`, four `float()`. Only the highest and the second bid are kept, 0 where there is none.

## Work

One iteration draws from `Rng(i)`: the day to replay (`14 + below(14)`), the days before it to learn from (`7 + below(8)`), and `least` (`60 + below(240)`), the fewest auctions to trust.

- Every auction with a bid belongs to four segments, from fine to coarse: `country|venue|block`, `country|venue`, `country` and `all`. A hash map from these strings holds two lists per segment: the highest bids and the second bids.
- A segment of fewer than `least` auctions gets no floor. For another, both lists are sorted, highest first. At floor `f` it would have earned the sum of the second bids that reach `f`, plus `f` for every other auction whose highest bid does. The best floor is always one of the highest bids, so one sweep down that list tries them all, moving a second pointer down the second bids. The most revenue wins, the lowest floor among equals.
- Replay: an auction takes the floor of the finest of its segments that has one, or keeps the floor it had if none has. It sells if the highest bid reaches the floor. The same is counted with the floor it had.
- Hash: the number of segments, the number with a floor; per segment with a floor, by key: the key, its auctions, the floor and the revenue expected per auction. Then per country in the order of `COUNTRIES`: auctions; plays sold and cents earned with the learnt floors; the same with the old ones; how many auctions took their floor from each of the four levels; the lift (`earned / old - 1`, 0 if the old floors earned nothing).
