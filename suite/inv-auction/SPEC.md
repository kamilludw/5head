# inv-auction

A day of ad requests through a small ad server: find the campaigns that target the screen, throw out those that may not play, sell the slot at the second price, and report at midnight.

## Input

- Pool: `makePool(2_000, 5)`, with `hourlyImpressions`.
- 500 campaigns from `Rng(5)`, ids from 1. Each draws, in this order:
  - `advertiser` (`1 + below(120)`; its category is `advertiser % 24`), `bidCents` (CPM, `200 + below(2300)`), `peakBoost` (`below(50)` percent, for the hours 7, 8, 16, 17 and 18), `budget` (`(20 + below(200)) * 50_000`), `capPerScreen` (`1 + below(6)` plays a day), `weekdays` (bit mask, `1 + below(127)`);
  - for each country whether it is targeted (`below(4) == 0`), for each venue (`below(3) == 0`);
  - an all-of rule with up to five parts: hours if `below(2) == 0` (from `below(24)`, for `6 + below(12)` hours, past midnight if need be); any of `4 + below(8)` tags if `below(3) == 0`; not a tag if `below(3) == 0`; portrait only if `below(4) == 0`; an audience of at least `below(12)` if `below(3) == 0`. A tag is `below(32)`.
- Money is in thousandths of a cent, so that a play costs CPM in cents times audience, exactly.

## One iteration

Weekday `i % 7`. The index maps country, then venue, to the campaigns that run that day, in id order. 60,000 requests, spread evenly over the day; request `n` arrives at second `floor(n * 86_400 / 60_000)` on screen `Rng(i).below(2_000)`. A closed screen is counted and skipped. The audience of a play is `1 + floor(impressions of that hour / 60)`.

For every campaign that the index gives, the bid is `bidCents`, or `floor(bidCents * (100 + peakBoost) / 100)` in a peak hour. The first reason that applies rejects it, and is counted per campaign:

1. `blocked`: the screen blocks the category;
2. `targeting`: the rule does not match;
3. `floor`: the bid is below the screen's floor;
4. `budget`: a play at the full bid would overspend;
5. `pacing`: `below(1000)` from the pacer's own `Rng(i + 1000)` is not below the campaign's rate;
6. `frequency`: the cap for this screen is reached;
7. `separation`: one of the last three plays on the screen was a competitor (same category, other advertiser), or the very last one was the same advertiser.

The highest bid wins, the lower id on ties. It pays one cent more than the runner-up, at least the floor and at most its bid; without a runner-up it pays the floor.

Every 900 seconds, before the next request, the pacer reviews all campaigns. Rates start at 1000. If more of the budget is gone than of the day, the rate becomes `max(10, floor(rate * 8 / 10))`, otherwise `min(1000, floor(rate * 11 / 10) + 1)`.

## Report

Built from the log of plays and the state of the campaigns. All of it is hashed, in this order:

- requests to closed screens, and requests nobody bought;
- per hour: requests to open screens, plays, and plays per request (0 without requests);
- per country with plays, by name: plays, audience, spend;
- per advertiser with plays, by spend descending, id: id, plays, spend, number of different screens;
- per campaign, by spend descending, id: id, plays, audience, spend, share of the budget, average CPM (0 without plays), and the seven rejection counts.
