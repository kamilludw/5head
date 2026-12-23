# cons-budget

Split the budgets of 30 campaigns over 48 groups of screens by simulated annealing, with hard limits, soft penalties and a final repair.

- Pool: `makePool(1_000, 7)`. A **group** is a market (country) and a kind of place (venue index modulo 4), numbered `market * 4 + kind`. Its audience is the sum of its screens' weekly impressions, its price per thousand impressions the mean of their floors, rounded down. Its people are the audience over 20, the number of times each sees the network in a week. What it can sell in a week is `audience / 1000 * price`.
- Money is counted in units of EUR 100. An allocation is a number of units per campaign and group.
- One iteration draws the campaigns from `Rng(i)` in the order of `drawCampaign`, then the moves. A campaign has a category (of 6), a budget (40-159 units), a value per thousand people reached (0.5-1.5 by kind of place, and a quarter of that outside its home markets, which are about a third of all), and up to three markets with a minimum (each 5-14 % of the budget, rounded down).
- **Hard limits**, never broken: a campaign's budget; and per category and group, a cap of 12 % of what the group can sell, rounded down to units.
- **Score**, to be maximised, the sum of
  - per campaign and group, value times the people reached in thousands, `people * (1 - exp(-impressions / people))`;
  - per group, `-0.5 * excess^2`, where the excess is what all campaigns spend there beyond a quarter of what it can sell (rounded down to units);
  - per campaign and market, `-0.2 * excess^2`, where the excess is spend beyond a quarter of the budget (rounded down);
  - per campaign and market, -6 for each unit missing from the minimum.
- **Annealing.** Start with nothing spent and make 320,000 moves. Each draws a campaign, groups `a` and `b`, 1-4 units and a kind (`below(4)`): 0 takes the units from `a`, 1 adds them to `b`, 2 and 3 shift them from `a` to `b`. A move that takes more than is there, breaks a hard limit or shifts a group to itself is skipped. The change in score is the difference in the terms that the move touches, first for `a`, then for `b`. Keep the move if it does not lower the score, or if it costs less than 30 temperatures and `Rng.float() < exp(change / temperature)`; else undo it. The temperature falls from 30 to 0.05 by the same factor on every move, skipped or not.
- **Repair**, by campaign and market, one unit at a time while a minimum is missed. The unit goes to the group of the market where the score gains most among those with room under the category cap. If the budget is spent, it comes from the group where it costs least, among those in other markets that then still have their minimum. The first of equals each time. If there is no such group, the rest stays missing.
- Hash: the units of every campaign and group, the exact score as kept while annealing and as computed from scratch after the repair, and the numbers of moves kept, units moved by the repair and units still missing.
