# npm-validate

Untyped code from npm: `ajv` and `joi` check bookings against the same rules, `lodash` turns the good ones into a statement per advertiser. TypeScript only.

- Setup: 20,000 bookings from `Rng(1)`: id, advertiser with contact, dates as day numbers, budget, a price per country, 1 to 4 lines with venue, size and hours, and optional notes. About one in six gets one of eight mistakes: a missing field, a wrong type, a value out of range, an unknown code, a bad id or address, an empty list, or an extra field. Then the compiled ajv schema and the joi schema.
- One iteration takes 6,000 bookings from a random place (`Rng(i)`). ajv checks all of them, joi the first 700 of them, both collecting every error. The rules are the same, so on those 700 the two must agree on what is valid; the program throws if they do not.
- Wrangling of what ajv accepts: `groupBy` advertiser, `merge` the settings of its bookings over the defaults (deep, later bookings win), `sumBy` budget, `countBy` venue over `flatMap` of the lines, `uniq` countries, `orderBy` total descending then name.
- Hash: per rejected booking its position, then `instancePath` and `keyword` of every ajv error, or `path` and `type` of every joi error; then the statements, in order.

Where the work goes: ajv turns the schema into JavaScript source in setup and loads it with `new Function`, so all of its checking is generated code, which `bun compile` interprets. joi walks its schema with ordinary code and is much slower per booking, hence fewer of them. lodash generates no code.

## Bun's own library

Bun has no schema validator, so plain TypeScript takes the place of all three packages. One hand-written validator (`bun/validate.ts`) goes through a booking field by field and collects every error. `Map.groupBy`, `Set`, spread and `Object.assign` do the wrangling.

- One validator is enough, so there is no second opinion to compare it with. The generator knows which bookings it spoiled; the program throws if the validator disagrees. It checks all 6,000 bookings and the first 700 of them once more, so that as many checks are made as by ajv and joi together.
- The same bookings are valid, and the errors have the paths, keywords and order of ajv's, with one exception: ajv reports an unknown country twice, as `enum` and as `propertyNames`, this validator once. There is nothing like joi's codes. So the checksum is another one.
- The statements are the same.
