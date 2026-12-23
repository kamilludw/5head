# sched-hours

Work out when 12,000 screens are open, in UTC, over three weeks in which the clocks change, and what is left of that for campaigns that run at certain hours.

- A **day** is a day number, 0 = 1970-01-01. A **minute** is counted from 1970-01-01 00:00. An interval goes from a minute to a later one, exclusive. All calendar arithmetic is written by hand.
- **Zones.** Six: UTC -60, 0, +60 and +120 minutes with summer time, 0 and +180 without. Summer time adds an hour from 01:00 UTC on the last Sunday of March until 01:00 UTC on the last Sunday of October, in every zone at the same instant.
- **Local to UTC.** A local minute that occurs twice in autumn is the first of the two. One that is skipped in spring becomes the instant of the change. So an interval may shrink, grow or vanish; empty ones are dropped.
- **Setup**: the screens, from `Rng(1)`. Each draws a zone `below(6)` and `style = below(5)`. Style 0 is open round the clock, 0 to 1440 on every day. Otherwise, for each weekday from Monday:
  - `below(8) == 0`: closed;
  - opens at `15 * (20 + below(24))` and closes at `15 * (72 + below(36))`, which may be after midnight and then belongs to the day it started on;
  - style 4 also closes for lunch: at `15 * (48 + below(8))`, for `15 * (1 + below(6))` minutes.
- **One iteration** draws from `Rng(i)`: the year `2026 + below(20)`, then the change, `below(2)`: spring or autumn. The window is 21 local days, from the Monday 13 days before the change. Then the campaigns, then the exceptions of each screen, just before it is computed.
- **Campaign**, 60 of them: the first day `below(14)` of the window and the number of days `1 + below(21 - first)`; the weekdays `1 + below(127)` as a set, bit 0 for Monday; `1 + below(2)` dayparts, each from `15 * below(96)` for `15 * (4 + below(48))` local minutes; `step = 3 + below(8)` and `offset = below(step)`: it runs on the screens whose index leaves `offset` when divided by `step`.
- **Exceptions**, `below(4)` per screen: a day `below(21)` of the window, then `below(3) == 0` closes it for `1 + below(3)` whole local days, else it is closed from `15 * below(96)` that day for `15 * (1 + below(32))` minutes.
- **Interval lists** are kept normal: sorted by start, no two overlap or touch. Three operations: make a list normal, subtract one from another, intersect two; the last two walk both lists once.
  1. For each campaign and zone: the dayparts of its days, in UTC.
  2. For each screen: its opening hours over the window, less its exceptions, both in UTC.
  3. For each screen and campaign that runs on it: the intersection of the two.
- Integers only.
- Hash: per screen the bounds of every interval it is available, and for each campaign on it the number of intervals and their minutes; at the end the minutes of each campaign.
