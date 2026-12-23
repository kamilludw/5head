# num-nbody

The classic n-body benchmark with more bodies: floating-point arithmetic on the fields of objects.

- One iteration builds 300 bodies from `Rng(i)`. Each draws, in this order: `x`, `y`, `z` (`float() * 20 - 10`), `vx`, `vy`, `vz` (`float() - 0.5`), `mass` (`0.1 + float()`). Then the first body's velocity takes up the total momentum of all bodies (`-px / mass`), so that the system stays put.
- 80 steps of `dt = 0.001`. A step goes over every pair `a < b` and pulls the two towards each other, then moves every body by its new velocity. With `d = a - b`, `d2 = dx² + dy² + dz² + 0.01` and `pull = dt / (d2 * sqrt(d2))`: `a.v -= d * b.mass * pull` and `b.v += d * a.mass * pull`. The 0.01 softens close encounters.
- The energy is the sum of `mass * v² / 2` minus `a.mass * b.mass / sqrt(d2)` for every pair.
- Hash: the energy before and after, then the position of every body.
