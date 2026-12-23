# ssp-caps

Frequency caps: how often a campaign may be shown to one device within the last hour and the last day.

- Setup: 2000 device ids from `Rng(31)`, 16 hexadecimal digits each: two `next()`, eight digits apiece.
- One iteration starts with nothing counted and draws everything from `Rng(i)`. First 60 campaigns: the cap per hour (`1 + below(3)`), then the cap per day (that plus `below(6)`). Then 100,000 requests, each with:
  1. the time: `below(5)` seconds after the one before, from 0; the stream covers about 55 hours;
  2. the device `floor(u * u * 2000)`, `u = float()`, so that some come back often;
  3. `2 + below(5)` candidate campaigns in order of preference, each `floor(v * v * 60)`, `v = float()`. All are drawn before the first is checked.
- The first candidate that is under both caps is served and counted, at the request's time. A candidate is refused by the day if its cap per day is reached, else by the hour if its cap per hour is.
- The windows slide: a serving at `t` counts while `t > now - 3600`, or `t > now - 86400`.
- State: a hash map from device id to a hash map from campaign to its servings, oldest first. A check drops the servings that have left the day from the front, and counts those in the hour from the back. It adds nothing to the maps.
- When a request's time reaches a multiple of 7200 seconds not seen yet, a sweep comes first: it drops the servings older than a day everywhere, then the campaigns without any, then the devices without any.
- Hash, per request: the campaign served, or 2^32 - 1. After each sweep: the servings dropped, the devices and the campaign entries that remain. At the end, per campaign: served, refused by the hour, refused by the day.
