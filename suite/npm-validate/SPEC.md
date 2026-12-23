# npm-validate

Untyped code from npm: `ajv` and `joi` check bookings against the same rules, `lodash` turns the good ones into a statement per advertiser. TypeScript only.

- Setup: 20,000 bookings from `Rng(1)`: id, advertiser with contact, dates as day numbers, budget, a price per country, 1 to 4 lines with venue, size and hours, and optional notes. About one in six gets one of eight mistakes: a missing field, a wrong type, a value out of range, an unknown code, a bad id or address, an empty list, or an extra field. Then the compiled ajv schema and the joi schema.
- One iteration takes 6,000 bookings from a random place (`Rng(i)`). ajv checks all of them, joi the first 700 of them, both collecting every error. The rules are the same, so on those 700 the two must agree on what is valid; the program throws if they do not.
- Wrangling of what ajv accepts: `groupBy` advertiser, `merge` the settings of its bookings over the defaults (deep, later bookings win), `sumBy` budget, `countBy` venue over `flatMap` of the lines, `uniq` countries, `orderBy` total descending then name.
- Hash: per rejected booking its position, then `instancePath` and `keyword` of every ajv error, or `path` and `type` of every joi error; then the statements, in order.

Where the work goes: ajv turns the schema into JavaScript source in setup and loads it with `new Function`, so all of its checking is generated code, which `bun compile` interprets. joi walks its schema with ordinary code and is much slower per booking, hence fewer of them. lodash generates no code.
