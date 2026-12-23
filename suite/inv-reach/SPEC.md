# inv-reach

What a planner sees after picking screens: how many people the plan reaches, how often, and what the sketch would have said.

- Pool: `makePool(400, 2)`. Audience: 200,000 people, numbered from 0.
- Setup, per screen: draw `floor(weeklyImpressions / 4)` contacts from `Rng(id)`. A contact is `u = float()`, person `floor(u * u * 200_000)`; squaring makes some people see far more than others. Keep them as
  - a bitmap of 6,250 32-bit words, bit `p % 32` of word `p / 32` for person `p`;
  - a HyperLogLog sketch of 4,096 one-byte registers over the murmur3 finaliser of `p + 1`. The top 12 bits pick the register, the rank is the leading zeros of the other 20 bits plus one.
- One iteration draws 24 plans from `Rng(i)`: a size (`6 + below(15)`), then that many different screens (`below(400)`, drawn again if already in the plan).
- Per plan:
  - reach curve: OR the bitmaps in plan order and count the union after every screen. The last value is the exact reach;
  - frequency: count each person's contacts by walking the set bits, then the number of people with 1, 2, ... 9 and 10 or more;
  - estimate: maximum of the sketches per register, `alpha * m * m / sum(2^-register)`, or `m * ln(m / zeros)` when that is at most `2.5 * m` and there are zero registers.
- Hash, per plan: the reach curve, the ten frequency counts, the estimate as a double.
