# sched-loop

Build the playlists of one day for 150 screens: 10-second slots, sold by share of voice, with separation rules.

- Pool: `makePool(3_000, 2)`. Campaigns: 400 from `Rng(11)`, drawn in the field order of `drawCampaign`: category, three countries, a venue it avoids, flight (starts on day 0-27, runs 7-34 days), days of the week, daypart, share (4-17 % of the screen's time in its daypart), spot length (1-3 slots), gap (2-9 slots between two of its plays), number of creatives.
- One iteration draws from `Rng(i)` the day (`14 + below(14)`; day 0 is a Monday), then 150 screens (`below(3000)` each).
- **Booking.** Walk the campaigns by id. One is booked on the screen if country, venue, blocked categories, flight, weekday and opening hours allow it, and no open hour of its daypart would then be sold beyond 95 %.
- **Playing.** A deficit-weighted round robin. Every booked campaign has a credit, starting at 0. In each open hour, from its first slot: among the campaigns active in that hour, take the one with the highest credit (first booked wins ties) that
  - has a credit of at least 0,
  - ends within the hour,
  - last ended at least `gap` slots ago,
  - has no play of its category that ended less than 4 slots ago.

  Every active campaign then earns `share * length`, up to a credit of 300, and the one that plays pays `100 * length`. If none qualifies, one slot of house content plays (campaign 0) and the active campaigns earn for one slot.
- Creatives rotate per booking; the 8 house creatives rotate per screen.
- Hash: every play of every playlist (slot, campaign, creative); then per campaign the slots it was sold (in hundredths) and the slots it got, summed over the screens.
