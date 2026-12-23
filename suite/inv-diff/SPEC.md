# inv-diff

Compare two nightly snapshots of the inventory, describe the difference as a patch, apply it, and prove that nothing is left over.

## Snapshots (setup)

Eight nights of about 20,000 screens. Each night is built from scratch, so no two share strings, as if read from separate files:

- All screens come from `makePool(22_800, 4)`; night 0 has the first 20,000.
- Night `n` is night `n - 1`, changed with `Rng(100 + n)`: every screen leaves if `below(50) == 0`; then every remaining one is edited if `below(20) == 0`, `1 + below(3)` times; then the next 400 screens of the pool join.
- An edit draws `below(9)`: a new floor, impressions, name suffix, position (up to 0.0005 degrees off), venue, a turned screen, opening hours, a tag dropped or added, or one blocked category flipped. It may leave the value as it was.
- Last, `Rng(200 + night)` shuffles the snapshot (Fisher-Yates, from the end).

## Iteration

`Rng(i)` draws `older` (`below(8)`) and `newer` (`(older + 1 + below(7)) % 8`).

- `diff(old, new)` indexes both sides by code in hash maps. The patch has the codes removed (in old order), the screens added (in new order), and for each changed screen (in new order) its code and a list of changes: field, value before, value after. All fields but id and code are compared, tags by content.
- `apply(old, patch)` goes through the old snapshot: skips what is removed, copies and edits what is changed, and passes on the rest uncopied. Added screens go to the end. It finds removals in a hash set and changes in a hash map.
- Proof: `diff(apply(old, patch), new)` must be empty and the sizes equal, or the program fails.

A patch refers to values in the snapshots and does not copy them.

## Hash

The number removed and their codes; the number added and their codes; the number changed, and for each its code, then per change the field's position in the list of fields and both values (numbers as floats; tags as their number, then each).

## Bun's own library

`Bun.deepEquals` tells whether a field has changed, in place of a comparison written by hand. The result is the same.
