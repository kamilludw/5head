# num-montecarlo

Will these campaigns deliver? Each is simulated day by day over many paths, and the answers are percentiles over the paths.

- One iteration simulates 16 campaigns, one after the other, with one generator, `Rng(i)`, for everything.
- A campaign draws, in this order: `weeks = 1 + below(4)`, `breaks = 6 + float() * 20` (ad breaks on offer on an average day), `winRate = 0.2 + float() * 0.4`, `outageRate = float() * 0.05` and `ambition = 0.8 + float() * 0.3`. Then `days = 7 * weeks`, `goal = floor(days * breaks * winRate * ambition)` plays, and `dailyCap = ceil(goal * 1.5 / days)`.
- A path starts by drawing `demand = 0.75 + float() * 0.5`, its market. It has delivered 0 plays. On each day `d` from 0, unless the goal has been reached:
  1. `outage = float() < outageRate`.
  2. `offered = poisson(breaks * WEEKDAYS[d % 7] * demand)`, the mean also times 0.25 in an outage; `WEEKDAYS = [0.9, 0.95, 1, 1.05, 1.2, 1.1, 0.8]`.
  3. The campaign bids more when it is behind: if `delivered * days < goal * d`, the rate is `min(0.95, winRate * 1.3)`, otherwise `winRate`.
  4. `won = binomial(offered, rate)`, and `min(won, dailyCap, goal - delivered)` is added to what has been delivered. If that reaches the goal, the path finishes on day `d + 1`.
- At the end of every seventh day the path notes what it has delivered. There are 1,000 paths per campaign.
- `poisson(mean)`: multiply `float()`s until the product is no longer above `exp(-mean)`; the result is the number of factors less one.
- `binomial(n, p)` by inversion, with one `float()` as `u`: with `q = 1 - p`, `chance = q^n` for 0 successes; while `u > chance` and the successes are fewer than `n`, take `chance` off `u`, add a success `x` and multiply `chance` by `(n + 1) * (p / q) / x - p / q`. `q^n` is computed by repeated squaring: `result = 1`; while `n > 0`, multiply the result by the base if `n` is odd, square the base, halve `n`.
- Report per campaign: for each week the 10th, 50th and 90th percentile (the values at places 99, 499 and 899 of the 1,000 when sorted); how many paths reached the goal; the sum of the days on which they did; mean and standard deviation (`sqrt(sum of squared deviations / 1000)`) of the plays delivered in the end, summed in the order of the paths.
- Hash: per campaign the goal, then the report in that order.
