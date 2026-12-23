# mem-columns

Reports over half a million plays held as columns: filter, group by two columns, aggregate, top 10.

- Columns: `day`, `hour`, `seconds`, `impressions` and `cents` are arrays of 32-bit integers. `country`, `city`, `venue`, `format`, `campaign` and `advertiser` are text with a dictionary: the distinct values in order of first appearance, and per row a 16-bit code, the value's place among them.
- Campaigns: 1,500 from `Rng(6)`. Campaign `c` has the name `<season> <product> <c>`, `SEASONS[below(4)]` then `PRODUCTS[below(12)]`, and then the advertiser `advertiser <below(200)>`.
- Rows: 500,000 from `Rng(7)`, on the screens of `makePool(20,000, 5)`. Row `r` is on day `floor(r * 90 / 500,000)`. It draws its screen, `floor(u * u * 20,000)` with `u = float()`; its campaign, `floor(v * v * 1500)` with `v = float()`; `hour = openHour + below(closeHour - openHour)`; `seconds = SECONDS[below(5)]`, 5, 10, 15, 20 or 30; `impressions = 1 + floor(weeklyImpressions * (50 + below(100)) / 10,000)`; `cents = 1 + floor(floorCents * (100 + below(200)) / 1000)`. Country, city and venue are the screen's, the format is `<width>x<height>`. All this is setup.
- One iteration runs 10 queries from `Rng(i)`. A query draws, in this order:
  1. Hours from `h = below(16)` to `h + 4 + below(8)`, inclusive.
  2. Days from `d = below(60)` to `d + 14 + below(28)`, inclusive.
  3. If `below(2)` is 0, the country is one of `3 + below(4)` values, each `COUNTRIES[below(12)]`. Otherwise the campaign's name contains `WORDS[below(16)]`: the seasons, then the products.
  4. `first = below(3)`: the filters run in the order `first`, `first + 1`, `first + 2` modulo 3 of the list above.
  5. Group columns: `a = below(6)`, `b = (a + 1 + below(5)) % 6`, in the order the text columns are named above.
  6. The measure, `below(3)`: `cents`, `impressions` or `seconds`.
  7. The ranking, `below(3)`: by total, by average or by rows.
- Filter: a selection vector of row numbers starts with all rows, and each filter narrows it in place. A text filter first tests every value of the dictionary, then looks up each row's code.
- Group: the number of a group is `codeA * sizeB + codeB`. Rows and the total of the measure are added up in two arrays with a place for every possible group.
- Rank: groups with fewer than 5 rows are left out. The list of the best 10 is kept sorted while going over the groups in order: highest value first, the lower group number on a tie. The average is `total / rows`.
- Hash: per query the number of rows selected and of groups that have rows; then per group in the list both texts, rows, total and average.
