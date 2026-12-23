# inv-reconcile

Match what was booked on 250 screens with the proof of play their players sent, in an interim report during the day.

## Setup

`Rng(77)` over `makePool(250, 12)`. All times are seconds since midnight. A creative is a number below 2000; `floor(creative / 10)` is its campaign. For each screen, in this order:

1. The error of its clock: `below(121) - 60` if `below(10) == 0`, else 0. Whether it sends proofs in batches: `below(20) == 0`. Its rotation: 12 creatives, `below(2000)` each.
2. From `openHour * 3600 + below(30)` until `closeHour * 3600`, a booking: creative `rotation[below(12)]`, seconds (10, 15, 20 or 30 by `below(4)`), price `20 + below(180)` cents. Then its fate, `below(100)`: below 4 it never plays; below 9 it plays `91 + below(2700)` seconds late; else `below(61) - 20` seconds off.
3. If it plays, a proof: the creative and the time by the player's clock. It is received `below(14_400)` seconds after the true time if the screen sends batches, else `below(120)`. If `below(100) == 0`, the same proof is sent again, with a delay of its own.
4. If `below(60) == 0`, a proof that nobody booked: creative `rotation[below(12)]`, true time `below(60)` after the booking's, and a delay as above.
5. The next booking starts `seconds + below(60)` later.

Bookings and proofs are numbered from 1 as they are made. Bookings are then sorted by time and id, proofs by the time received and id.

## Work

One iteration reports as of `asOf = 36_000 + Rng(i).below(57_600)`: it takes the bookings up to then and the proofs received by then.

- Both lists are grouped by screen code in a hash map. The proofs of a screen are sorted by time, then id.
- Bookings claim proofs of the same creative, each proof once, in two passes over the bookings in order. In the first a booking takes the earliest free proof from 90 seconds before to 90 seconds after its time: `matched`. In the second, one still without takes the earliest free proof 91 to 1800 seconds after: `late`. Otherwise it is `missing`. Proofs left over are `extra`. The start of the window only moves forward, so a pass is one sweep over the proofs.
- A matched play is billed at its price, a late one at half, rounded down.
- Hash, per screen by code: the code, the numbers matched, late, missing and extra, the cents billed, the mean drift of its matched plays in seconds (0 if none), the ids of the missing bookings, the ids of the extra proofs. Then per campaign by number, if it has bookings: the number, matched, late, missing, cents booked and cents billed.
