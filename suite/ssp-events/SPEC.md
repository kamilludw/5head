# ssp-events

A stream of win, loss and play notices that arrive late, twice and out of order: drop the repeats, join wins with their plays, and sum up each minute once it is over.

## The stream (setup)

240,000 bids from `Rng(63)`; times are in milliseconds from 0. For bid `b`, from 0:

1. Its time is `below(60)` after the one before; its campaign `floor(u * u * 40)`, `u = float()`; its id `b * 0x9e3779b1` modulo 2^32 as 8 hexadecimal digits.
2. If `below(100) < 35` it wins, for `100 + below(900)` cents. Unless `below(10) == 0`, a play follows `1000 + below(240_000)` after the bid, of 10, 15, 20 or 30 seconds by `below(4)`.
3. Otherwise it loses, for reason `below(4)`. If `below(200) == 0`, a play follows all the same, drawn like the other.
4. Each notice, right after its own draws, is sent. It arrives after a delay: `below(100)` below 80 means `below(2000)`, below 97 `below(60_000)`, else `below(900_000)`. If `below(20) == 0` it is sent again and arrives once more, `below(1_200_000)` after the first time if `below(10) == 0`, else `below(60_000)`.

A notice's id is `<bid id>-win`, `-loss` or `-play`; a win or loss has the time of the bid. The stream is sorted by time of arrival, then by the order in which it was made.

## Work

One iteration draws from `Rng(i)` where its 200,000 consecutive notices start (`below(notices - 200_000)`) and the lateness allowed, `30_000 + below(90_000)`. The state starts empty. For each notice, in order:

1. Forget the ids that arrived 10 minutes ago or longer. Give up on the wins and plays that have waited for the other half for 15 minutes or longer, counting each for its campaign: a win as unplayed, a play as orphaned. Both are queues in order of arrival beside a hash set and a hash map.
2. If the id is known, the notice is a duplicate and dropped. Else remember it.
3. If the notice's minute (`floor(at / 60_000)`) is closed, it is too late and dropped.
4. Count it in the window of its minute, a hash map from minute to a hash map from campaign to sums: wins and their cents, losses by reason, plays and their seconds.
5. A win looks for its play by bid id and a play for its win, in a hash map. If the other half waits there, it is taken out, and the pair counts in the same window: pairs, cents, and the time from win to play. Else the notice waits.
6. The watermark is the latest time seen less the lateness. All minutes that end at or before it close, in order.

At the end the windows that remain close too.

Hash, per window as it closes: the minute, the number of campaigns, then per campaign by number the ten sums and the number. At the end: duplicates, late ones, ids still known, halves still waiting; per campaign the unplayed and the orphaned.
