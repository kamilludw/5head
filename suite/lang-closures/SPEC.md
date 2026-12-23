# lang-closures

Price rules put together at run time from closures: 500 chains of 3 to 8 rules, 2,000 prices through every chain.

- A rule is a function from a price to a price (doubles, in cents). Every maker below returns a new closure over its parameters; two of them also capture state that changes with each call.

| maker | price becomes |
|---|---|
| `scale(factor)` | `price * factor` |
| `add(amount)` | `price + amount` |
| `clamp(low, high)` | `min(max(price, low), high)` |
| `roundTo(step)` | `floor(price / step + 0.5) * step` |
| `when(threshold, above, below)` | `above(price)` if `price >= threshold`, else `below(price)` |
| `everyNth(n, rule)` | counts its calls; `rule(price)` on call n, 2n, 3n and so on, else the price as it is |
| `towardsMean(weight)` | running mean of the prices seen, this one included: `count += 1`, `mean += (price - mean) / count`; then `price + (mean - price) * weight` |
| `compose(first, second)` | `second(first(price))` |

- One iteration draws from `Rng(i)`.
  - First the 500 chains. A chain draws its length, `3 + below(6)`, then its rules; they are folded from the left with `compose`, so a chain is itself one closure.
  - A rule draws `below(8)`. 0 to 3: a simple rule. 4, 5: `when`, which draws its threshold (`200 + float() * 1200`) and two simple rules. 6: `everyNth` of `2 + below(9)` and a simple rule. 7: `towardsMean(float() * 0.5)`.
  - A simple rule draws `below(4)`: `scale(0.8 + float() * 0.4)`, `add((float() - 0.4) * 200)`, `clamp` with `low = 50 + float() * 400` and `high = low + 200 + float() * 1500`, or `roundTo(5 * (1 + below(10)))`.
  - Then 2,000 times a price, `50 + float() * 1950`, which goes through every chain in turn. Each chain adds up its results.
- Hash: the total of every chain.
