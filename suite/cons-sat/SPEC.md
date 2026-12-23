# cons-sat

Decide whether sets of yes-or-no rules can all hold: DPLL with two watched literals. Random 3-SAT near the hard ratio, and two kinds of rules with structure.

- **Formula.** Variables from 0; the literal `2 * v` says that `v` is true, `2 * v + 1` that it is false. A clause is a list of literals, a formula a list of clauses.
- One iteration draws from `Rng(i)`, in this order, and solves each formula before drawing the next:
  - 8 **random** formulas: 110 variables, 468 clauses of 3 literals. A clause draws `below(110)` until it has three different variables; after each new one, `below(2)` is added to its literal.
  - 10 **colourings**: 120 screens and 3 creatives, and pairs of screens in sight of each other that must not show the same one. Variable `3 * s + c`: screen `s` shows creative `c`. The first clause fixes screen 0 to creative 0; then a clause per screen, that it shows one of the three. Then 276 pairs: a screen `below(120)`, another at `(screen + 1 + below(119)) % 120`, and for each creative the clause that not both show it. The same pair may come twice.
  - 1 **pigeonhole**: 8 creatives, each needs one of 7 slots, no two share one; this cannot be done. Variable `P[7 * creative + slot]`, `P` being a random order of the 56 variables: from the last position `k` down to 1, swap with `below(k + 1)`. First a clause per creative, then for each slot and each pair of creatives, in order, that not both take it.
- **Search.** Clauses of one literal are set first. Then: propagate; if nothing is left to set, the formula holds; else decide the next variable. A conflict undoes everything back to the last decision that was not turned round yet and turns it round; if there is none, the formula cannot hold. No learning, no restarts.
- **Branching.** Each clause gives each of its literals `64 >> length` points, once, at the start. Variables are decided in the order of the points of both their literals, highest first, then lowest index. The literal with more points is tried first, the true one on a tie.
- **Watches.** Each clause of two or more literals watches its first two places. Each literal has a list of the clauses that watch it, at first in the order of the clauses. When a literal becomes false, its list is walked in order:
  - The false literal is swapped to the second place.
  - If the first is true, the clause stays on the list.
  - Else the first literal from the third place on that is not false changes places with the false one, and the clause moves to the end of that one's list.
  - Else the clause stays, and its first literal is set; if that one is false already, it's a conflict, and the rest of the list stays as it is.
- It gives up when it is about to take decision 20,001.
- Hash, per formula: the outcome (0 holds, 1 cannot hold, 2 gave up), the numbers of decisions, of literals set by propagation and of conflicts. If it holds: how many clauses of the formula as drawn the model satisfies, which must be all, and the value of each variable.
