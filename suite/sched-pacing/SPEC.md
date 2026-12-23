# sched-pacing

Pace 120 campaigns with impression goals over a four-week flight on 650 screens: an hourly controller, a daily replan, and a network that misbehaves.

- Pool: `makePool(650, 4)`, with `hourlyImpressions` as the forecast for each screen and hour of the week. Hour 0 of the flight is a Monday, 00:00.
- One iteration draws from `Rng(i)`: the campaigns, in the field order of `drawCampaign`, then the disturbances of each hour.
- **Campaign.** Runs on the screens in its three countries that do not block its category, from its first to its last day. Its goal is 1-8 % of the forecast of those screens over those days, rounded down.
- **Replan**, at the start of each day, before its first disturbances. Every campaign in flight aims for `remaining goal / days left` and starts the day at rate 1. The aim is spread over its screens that are up, in proportion to their forecast for the day: that gives the lines of each screen, in order of campaign.
- **Disturbances**, at the start of each hour. With chance 1/2 a random screen goes down for `4 + below(60)` hours. With chance 1/24 other buyers take 40-90 % of the impressions in a random country for `3 + below(10)` hours. A newer one replaces an older one.
- **Serving**, screen by screen. A line asks for `quota * (hour's forecast / day's forecast) * rate`. If the lines of a screen together ask for more than its supply (the forecast less what other buyers took, rounded down), all are scaled down alike. A line serves whole impressions, rounded down.
- **Controller**, after each hour. The share of the aim that should be served by now is the network's forecast for the day so far over that for the whole day. The rate is multiplied by `1 + 2 * (planned - served) / aim`, where that correction is held between -20 % and +20 %, and the rate between 0.25 and 4.
- Doubles throughout, except the counts of impressions.
- Hash: per day and campaign in flight, the impressions served so far and the exact rate; at the end, per campaign, the goal and the shortfall.
