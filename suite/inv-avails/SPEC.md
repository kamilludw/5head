# inv-avails

A share-of-voice calendar: how much of every hour of every screen is still free, while holds come and go.

- Setup: `makePool(3000, 5)`; a grid of expected impressions per screen and hour of the week (`hourlyImpressions`, 168 columns); per country the positions of its screens, in pool order.
- The calendar is a grid of bytes, screens x 1,008 hours (six weeks from a Monday, 00:00): the free share of voice in percent. Every iteration starts with a new one, all 100.
- A request is a list of screens, a list of days, a daypart (from hour, to hour) and a share. It covers, on its days, the hours of the daypart in which the screen is open; the others are ignored.
- Drawing a request from the rng, in this order: country (`below(12)`), number of screens (`20 + below(100)`, at most all), first of them (`below(size - number + 1)`; they are neighbours in the country's list), first day (`below(42)`), number of days (`1 + below(min(28, 42 - first))`), weekdays (`below(4)`: 0 and 1 all, 2 Monday to Friday, 3 the weekend; other days are dropped), daypart (`below(6)`: 6-10, 10-16, 16-20, 20-24, 6-20, 0-24), share (`5 * (1 + below(8))`).
- One iteration is 3,000 events from `Rng(i)`, each `below(10)`:
  - 0 to 4, **hold**: draw a request. If every covered hour has the share free, take it from all of them and remember the hold; otherwise change nothing and report the first screen and hour (in the order of the request) that is short.
  - 5 or 6, **release**: give back a random hold (`below(holds)`); the last hold takes its place in the list. With no holds, nothing is drawn.
  - 7 to 9, **query**: draw a request and answer, over the covered hours: the lowest free share (100 if none are covered), the free impressions (`floor(sum(expected * free) / 100)`), and how many screens have the share free throughout (a screen with no covered hours has).
- Hash: hold: 0 if placed, else 1, screen, hour. Release: the position. Query: the three answers, the impressions also divided by 2^32. At the end the number of holds, then per screen the sum of its row.
