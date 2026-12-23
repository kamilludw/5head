# inv-forecast

Forecast next week's impressions per hour for each screen, with a seasonal model whose parameters are chosen by backtest.

## History (setup)

Six weeks of hourly impressions (1,008 floats) for each screen of `makePool(3000, 6)`, in one array. Per screen, `Rng(10_000 + id)` draws the growth per week (`(float() - 0.3) * 0.05`) and the noise (`0.05 + float() * 0.25`). Hour `t` is 0, and draws nothing, where `hourlyImpressions` is 0; otherwise it is `hourly[t % 168] * (1 + growth * t / 168) * (1 + noise * g)`, rounded, at least 0, with `g` normal by Box-Muller: `sqrt(-2 ln(1 - float())) * cos(2 pi float())`. After that, if `below(4) == 0`, the screen has an outage: `1 + below(24)` hours of 0 from hour `below(1008)`.

## Model

Additive Holt-Winters with a season of 168 hours. With `m1` and `m2` the means of the first two weeks, it starts at the end of the first week with trend `b = (m2 - m1) / 168`, level `m1 + b * 83.5` and season `s[h] = y[h] - (m1 + b * (h - 83.5))`: exact for a straight line plus a season. Every later hour `t`, with `h = t % 168`, updates it:

    level' = alpha * (y - s[h]) + (1 - alpha) * (level + b)
    b      = beta * (level' - level) + (1 - beta) * b
    s[h]   = gamma * (y - level') + (1 - gamma) * s[h]

The forecast for hour `h` of the next week is `max(level + (h + 1) * b + s[h], 0)`.

## Iteration

`Rng(i)` draws `first` (`below(3000)`); the iteration forecasts screens `(first + 7n) % 3000` for `n` below 300. For each:

1. Fit every combination of alpha (0.05, 0.2, 0.5), beta (0, 0.01) and gamma (0.1, 0.4), in this nesting, to the first five weeks, forecast the sixth, and take the mean absolute error.
2. Keep the combination with the lowest error, the first of equals.
3. Fit that one to all six weeks and forecast the seventh.

Hash, per screen: position of the chosen combination, its error, and the 168 forecasts.
