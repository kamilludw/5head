# npm-immer

An editor for campaigns: `immer` turns changes to a draft into a new state with patches, `date-fns` does the calendar. TypeScript only.

- Setup: 200 campaigns from `Rng(1)`, each with 1 to 4 lines, each with 1 to 4 flights of up to 43 days, a list of blackout days and a record of tags. Days are text, `YYYY-MM-DD`. The state is frozen, as Immer does by default.
- One iteration starts from that state and takes 400 steps drawn from `Rng(i)`. One in six takes back the last change that still stands, by applying its inverse patches, if there is any. The others run one of twelve actions through `produceWithPatches`: shift a flight by business days, extend it to the end of a month, split it, cancel it unless it is the last of its line, move budget to the next flight, black out a day, merge the flights of a line that overlap, copy a line some weeks later, toggle a tag, start all flights of a campaign on a Monday, set the status, move a campaign up in the list.
- A second copy of the state receives nothing but the patches (`applyPatches`).
- At the end the first 20 campaigns that changed get a plan: every flight spreads its budget evenly over its days, without blackouts, and without weekends unless the line is tagged `weekend`; days and cents are added up by ISO week.
- Hash: operation and path of every patch; then, from the second copy, the campaigns that are no longer the same object as at the start, in list order, with all their fields; then the plans.

Dates are UTC only. `days.ts` has a small subclass of `Date` whose getters and setters are the UTC ones; date-fns makes its results of the class it is given, so nothing reads the zone of the machine. No function is used that reads the clock or a locale.

Where the work goes: Immer wraps every object that a change touches in a `Proxy`. date-fns makes a new `Date` in almost every call. Neither generates code.

## Bun's own library

No packages: `Temporal.PlainDate` in place of `date-fns`, and plain immutable updates in place of `immer`.

- An action returns a new state that shares what it leaves alone with the old one (`bun/actions.ts`). `bun/patches.ts` compares two states, passing over all that they share, and lists the differences as patches; the inverse patches are the same comparison the other way round. It also applies patches, copying each object on the way once.
- States and plans are the same after every step. So are the patches, except that merging flights gives a patch per field that changed, where Immer replaces the list. But they often come in another order, so the checksum is another one.
- Nothing freezes the state.
