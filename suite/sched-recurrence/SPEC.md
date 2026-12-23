# sched-recurrence

Expand the recurring schedules of 300 campaigns into plays on 8 screens each over a year, and run the year through a timer wheel.

- A **day** is a day number, 0 = 1970-01-01. A **minute** is counted from 1970-01-01 00:00 UTC. All civil-date arithmetic is written by hand.
- One iteration draws everything from `Rng(i)`: the year (`2026 + below(4)`), then each rule in the field order of `drawRule`, followed by its 8 zones.
- **Rule.** A pattern, a first day, an end (last day, or a number of occurrences), excluded days, and a daypart in local minutes (which may end after midnight). Patterns:
  - daily: every `interval` days;
  - weekly: on a set of weekdays, every `interval` weeks, counted from the Monday of the first week;
  - monthly: on a day of the month (months without it are skipped) or on the nth or last given weekday, every `interval` months.

  An excluded day still counts towards the number of occurrences. Nothing is scheduled after 31 December.
- **Zone.** An offset from UTC in minutes, and whether it has summer time. Summer time adds an hour from 01:00 UTC on the last Sunday of March until 01:00 UTC on the last Sunday of October. A local time that is skipped in spring moves on by an hour; one that occurs twice in autumn is the first of the two.
- **Timers.** One per play, that is per occurrence and zone, numbered from 0 in the order rule, zone, day. It fires at the start of the play, then again at its end. One scheduled for the past fires in the next minute, which happens when the spring change swallows a short daypart.
- **Wheel.** Hierarchical: 4 levels of 64 buckets; a bucket on level `k` spans `64^k` minutes; buckets are doubly linked lists of timers. It starts 2 days before 1 January and ticks every minute for 370 days. Timers due in the same minute fire in order of number.
- After each start, one draw `below(16)`: 0 cancels a random play (unless it has ended), 1 postpones a random play by `1 + below(4320)` minutes (if it has not started).
- Hash: per firing the minute since the wheel's start, the timer's number and how many plays of its rule are then live; at the end the number of plays, and of cancellations and postponements that took effect.
