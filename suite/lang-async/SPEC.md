# lang-async

Thousands of small tasks on one thread, with a semaphore, a bounded queue and fan-out with join. Nothing waits for a clock or the network, so the time goes to starting, suspending and waking tasks.

- One iteration draws `base` from `Rng(i).next()` and starts 10,000 probe tasks, one per screen, all at once, and 16 collector tasks.
- `mix(a, b)`: `x = (a ^ b) * 0x9e3779b1`, then `x ^ (x >>> 15)`, in 32 bits.
- A step is an asynchronous function: it lets the other tasks run, then returns `mix(state, word)`.
- Probe `s`: takes one of 64 permits; from `state = mix(base, s)` it awaits `3 + state % 4` steps, one after the other, step `n` with word `n` and the state so far; gives the permit back; then puts `{screen: s, state}` into a queue with room for 128, and waits if that is full.
- Collector: takes reports from the queue until it is closed and empty. For each it starts 4 part tasks and joins them. Part `p` awaits two steps from `mix(state, p)`, with words 0 and 1. The outcome for the screen is the four parts folded in their order: `value = mix(value, part)` from `value = state`. A collector keeps its outcomes in a list and returns it.
- When every probe has ended, the queue is closed; then the collectors are joined and their outcomes go into one array by screen. So the result does not depend on who ran when.
- Hash: the value of every screen, in order.

What the languages bring: TypeScript has only promises, so the semaphore and the queue are written by hand on top of them, with waiters served first come, first served; a step awaits a resolved promise. Go uses goroutines, buffered channels for both and `sync.WaitGroup`; a step calls `runtime.Gosched`. Go would spread goroutines over all cores, so the program sets `GOMAXPROCS(1)`: one thread is what this project is about, and the other two have no more. Rust uses tokio's current-thread runtime with its `Semaphore`, `mpsc` and `yield_now`; its queue has a single receiver, which the collectors share behind an asynchronous mutex.

Haskell uses the runtime's own threads through `async`, all on one core because the program isn't linked with `-threaded`. `QSem` is the semaphore; the queue is a `Chan` with a second `QSem` for its free places, closed with one end marker for each collector; a step calls `yield`. An STM queue would wake every waiting probe for each free place.
