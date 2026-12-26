# mem-events

Event sourcing: the log of what happened is the truth, and the state of accounts and campaigns is what folding it gives. Snapshots make it cheap to ask for the state at any point in the past.

- The log is a list of events in order of time, each an object of its own kind: a discriminated union in TypeScript, an interface with a type switch in Go, an enum in Rust, records of one base type in C# and Java. `at` is in seconds, and each event is `1 + below(20)` later than the one before; the first starts from 0.
- State: a hash map of accounts and one of campaigns, both by id, and the number of events `ignored`. An account has id, name, credit, balance and spent (cents), and the list of its campaigns. A campaign has id, account, name, budget and spent (cents), impressions, plays, refused plays, time and screen of the last play (0 before the first), since when it is paused, if it is, and for how many seconds it has been paused before. Names are shared with the event, not copied (`Rc<str>` in Rust, because strings are shared anyway in the other two).
- What each event does:
  - `accountOpened` (account, name, creditCents): a new account with balance 0.
  - `campaignCreated` (campaign, account, name, budgetCents): a new campaign, added to the list of its account.
  - `deposited` (account, cents): adds to the balance.
  - `paused` (campaign): counts as ignored if it is paused already.
  - `resumed` (campaign): adds the seconds since it was paused; ignored if it is not paused.
  - `budgetMoved` (from, to, cents): moves that much of the budget to another campaign, but no more than `from` has not spent.
  - `refunded` (campaign, cents): takes that much, but no more than was spent, off what campaign and account have spent and adds it to the balance.
  - `played` (campaign, screen, cents, impressions): refused if the campaign is paused, if its budget would be exceeded or if the balance would fall below minus the credit. Otherwise campaign and account spend the cents, the balance falls, and plays, impressions and last play are updated.
- Making the next event from the live state: the time, then `k = below(1000)`. New ids count up from 1; "a campaign" is `1 + below(number of campaigns)`, "an account" likewise. Fields are drawn in the order given.
  - `k < 5`: `accountOpened`, name `account <id>`, credit `below(50,000)`.
  - `k < 30`: `campaignCreated` for an account, name `campaign <id>`, budget `2000 + below(10,000)`.
  - `k < 70`: `deposited`, an account, `1000 + below(6000)`.
  - `k < 80`: `paused`, a campaign. `k < 100`: `resumed`, a campaign.
  - `k < 120`: `budgetMoved` from a campaign to the one at `below(length)` of its account's list, `1 + below(3000)`.
  - `k < 140`: `refunded`, a campaign, `1 + below(500)`.
  - otherwise `played`, a campaign, screen `1 + below(100,000)`, cents `1 + below(300)`, impressions `1 + below(200)`.
  - The first event of the log is an `accountOpened` and the second a `campaignCreated`, with the draws above but without `k`.
- Snapshots: a deep copy of the state after every 40,000 events, and the empty state before the first. State at time `t`: find the number of events with `at <= t` by binary search, copy the last snapshot that has no more events than that, and fold the events in between. In Haskell the state is immutable, so that a snapshot and a replay share it and nothing is copied. In Arnie they share it too, but the first change after that copies the map; its keys are the ids as text.
- Setup: 400,000 events from `Rng(1)`, folded into the live state as they are made.
- One iteration, from `Rng(i + 10)`: 2000 new events; then 30 times the state at `below(time of the last event + 1)`.
- Hash of a state: the number of accounts and of campaigns; `ignored`; the sums over accounts of balance and spent; the sums over campaigns of budget, impressions, plays, refused and paused seconds; id, name, spent and number of campaigns of the 5 accounts that spent most (the lower id on a tie); then, if there are campaigns, 100 times every field of a campaign drawn as above, in the order they are listed, with 0 if it is not paused.
