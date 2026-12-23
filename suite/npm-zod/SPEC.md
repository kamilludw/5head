# npm-zod

Zod 4 checks campaign documents and turns them into typed values. TypeScript only; Zod's own configuration is left alone.

- Setup: 12,000 documents from `Rng(1)`, as `JSON.parse` would give them. A document has an id, a name with stray spaces, an advertiser with a contact, a flight, a budget, a goal, targeting, 1 to 4 creatives, 1 to 6 line items, and sometimes notes; optional fields are often missing. About one in four gets one of 14 mistakes: a missing object, a wrong type, a bad address, an impossible date, an end before the start, an unknown goal, a share above 100, an unknown country, hours that end before they start, a creative with four errors, a line item without its creative, an empty list, a badly written amount, or an extra field.
- The schema has strict objects throughout, a union of a whole number of cents and an amount as text, discriminated unions for goals (by `kind`) and creatives (by `type`), a tuple with a refinement for hours, a partial record by weekday, defaults, and refinements across fields: a flight must not end before it starts, a line item must name an existing creative.
- Transforms: names and tags are trimmed, tags put in lower case, days become day numbers since 1970, both forms of the budget become cents and a currency, prices written as text become numbers, and the campaign gets its number of days.
- One iteration runs `safeParse` on 1,500 documents from a random place (`Rng(i)`). The generator knows which documents it spoiled; the program throws if Zod disagrees.
- Hash: every field of each parsed value; for a rejected document its position, then path and code of every issue in Zod's order. Messages are not hashed.

An impossible date yields two issues: Zod still runs the refinement of the flight, and that fails as well.

Where the work goes: Zod writes the reader of each object schema as JavaScript source and loads it with `new Function` on first use, code which `bun compile` interprets. Checks, unions, transforms and issues are ordinary code.

## Bun's own library

Bun has no schema validator, so plain TypeScript takes the place of Zod. `bun/part.ts` is a small class for a value in a document that knows its place and reports what is wrong with it; `bun/campaign.ts` has the types and reads them, field by field. The types are written by hand, as nothing derives them from a schema.

For these documents the parsed values are the same, and so are the paths, codes and order of the issues; an impossible date yields two here as well.
