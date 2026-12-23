# num-regression

Learns from past offers which ones get accepted: logistic regression on sparse features, trained by stochastic gradient descent.

- Features: number 0 is the bias. Then come ten categorical fields with `[12, 16, 24, 7, 5, 24, 120, 500, 2000, 10000]` values (country, venue, hour, weekday, format, category, city, campaign, creative, screen), one feature per value, field after field; then 32 tags; then 2 numeric features. That makes 12,743.
- Hidden weights: from `Rng(1)`, one per feature in order: `(float() + float() + float() - 1.5) * 1.2`.
- Rows: 60,000 from `Rng(2)`; the first 50,000 are for training, the others are held out. A row lists its features with their values in this order: the bias with 1; per field `floor(u * u * size)`, `u = float()`, with 1; the tags `(start + 7k) % 32` for `k < count`, where `start = below(32)` and then `count = below(5)`, with 1; both numeric features with `float() * 2 - 1`. Then the row is accepted if `float() < sigmoid(score)`, where the score is the sum of hidden weight times value, in the order of the list.
- Rows are kept in compressed form: one array of features and one of values for all rows, and where each row starts. This is setup.
- `sigmoid(x) = 1 / (1 + exp(-x))`.
- One iteration trains one model from weights of 0. From `Rng(i)`: `startRate = 0.05 + float() * 0.15`, `decay = float() * 0.001`. The order of the training rows starts as 0, 1, 2 and so on.
- 4 epochs. Each first shuffles the order it finds (for `k` from the last place down to 1, swap places `k` and `below(k + 1)`), then takes one step per row. Step `s`, counted from 0 over all epochs, has `rate = startRate / (1 + s / 50,000)` and `slope = sigmoid(score) - accepted` (1 or 0). Then every feature of the row gets `w -= rate * (slope * value + decay * w)`.
- After each epoch the held-out rows are scored: log-loss (the mean of `-ln(p)` for accepted rows and `-ln(1 - p)` for the others, the argument of `ln` never below 1e-15) and the number of rows for which `p >= 0.5` was right.
- After the last epoch, calibration: held-out rows fall into ten bins, `min(9, floor(p * 10))`, each with its number of rows, how many were accepted, and the sum of `p`.
- Hash: per epoch the log-loss and the number right; per bin its three numbers; every weight.
