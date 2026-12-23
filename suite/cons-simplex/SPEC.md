# cons-simplex

Spread the delivery of 10 campaigns over 24 screens so that it earns the most attention: a linear programme, solved by the two-phase simplex method on a dense tableau. Some of them have no solution.

- One iteration draws 36 programmes from `Rng(i)` and solves each before it draws the next. Everything is a double; quantities are in thousands of impressions, `u` is `float()`.
- **Drawing.** The capacity of each screen, `20 + 60 * u`. Then per campaign:
  - its goal `30 + 90 * u`, its station share `0.1 + 0.3 * u`, its budget factor `0.8 + 0.3 * u`;
  - for each screen `below(100) < 45`: it may run there, with attention `1 + 9 * u`, then price `2 + 8 * u`, per thousand.
- **Variables**: how much each campaign delivers on each screen where it may run, by campaign, then screen. All are at least 0. The objective is the sum of attention times delivery, to be maximised.
- **Rows**, in this order: for each screen, the deliveries there are at most its capacity. For each campaign:
  - its deliveries are equal to its goal;
  - those on the first 8 screens, the stations, are at least `station share * goal`;
  - their cost is at most `budget factor * goal * sum of its prices / max(1, their number)`.
- **Tableau.** One array of doubles per row. Column 0 is the limit, then come the variables, then a slack (+1) for each "at most" and a surplus (-1) for each "at least" row, in the order of the rows, then an artificial variable (+1) for each row that is not "at most". The basis starts with the slacks and the artificials. A row of gains holds what the objective gains per unit of each column; its column 0 is minus the value of the objective.
- **Gains** for given costs: the costs, less `cost of the basic variable * row` for each row in order, skipping those that cost 0.
- **Pivot.** Divide the pivot row by the pivot element, from left to right. Then for every other row in order, and last the gains, subtract `factor * pivot row`, `factor` being the row's element in the pivot column, unless it is 0. All columns take part, also those known to become 0 or 1.
- **Bland's rule.** The column with the lowest index that gains more than `1e-9` enters. Of the rows whose element there is above `1e-9`, the one with the smallest `limit / element` leaves; on an exact tie the one whose basic variable has the lowest index.
- **Phase 1** maximises minus the sum of the artificials. If more than `1e-7` of them is left, the programme is infeasible. An artificial that is still in the basis, at 0, is swapped for the first real column whose element in its row is not within `1e-9` of 0; without one the row is redundant and stays. Then the artificial columns are cut off.
- **Phase 2** maximises the objective from there.
- It gives up when it is about to take pivot 5,001: with rounding, Bland's rule is no longer a proof.
- Hash, per programme: the outcome (0 optimal, 1 infeasible, 2 unbounded, 3 gave up) and the number of pivots, the swaps after phase 1 included. If infeasible, what is left of the artificials. If optimal, the objective, every variable, and the shadow price of each screen (minus the gain of its slack). Each `x` as the integer `floor(x * 1e6 + 0.5)`.
