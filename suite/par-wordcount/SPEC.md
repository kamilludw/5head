# par-wordcount

Counts the words of 16 MB of text on 4 threads. All threads read the same bytes; each builds a hash map of its own and hands it to the main thread, which merges the four and takes the most frequent words.

- A word is a longest run of ASCII letters; upper and lower case are the same.
- Setup, from `Rng(1)`: a vocabulary of 100,000 words of `1 + below(4)` syllables each (`below(24)`, list in the sources; words may repeat), then ASCII text until it has at least 20,000,000 bytes. A step of the text draws `u = float()` and writes word `floor(u * u * u * 100,000)`, which makes the first words the most frequent. Its first letter is a capital at the start of a sentence, otherwise if `below(20)` is 0 (not drawn at the start of a sentence). Then `below(16)` says what follows: 0 `, `; 1 `. `, and a new sentence starts; 2 `-`; 3 a line feed; 4 a space, `below(1000)` and a space; otherwise a space. The text starts with a sentence.
- One iteration counts 16,000,000 bytes from `start = Rng(i).below(4,000,001)` on. The five cuts at `start + t * 4,000,000` each move forward to the first byte that is no letter, so that no word is counted twice or in halves. Part `t` lies between cuts `t` and `t + 1`.
- A thread makes a lower-case copy of its part as a string, goes through its words and counts them in a hash map from word to number. The map is its answer.
- The main thread adds the four maps up in a new one, sorts the entries by count, highest first, then by word, and keeps the first 1,000.
- Threads: exactly 4. TypeScript keeps 4 workers for the whole run; they get the text once, as a `SharedArrayBuffer`, then only the cuts, and answer with a `Map`, which `postMessage` clones. Go starts 4 goroutines per iteration, Rust 4 scoped threads; their maps just change hands. So do Haskell's, from 4 threads with `forConcurrently`, each of which evaluates its map; the words are slices of the thread's `ByteString`. Starting the JavaScript workers is part of setup.
- OCaml keeps a `domainslib` pool of 4 domains for the whole run, the main one included, and gives it 4 tasks per iteration. Each word is a string of its own, since OCaml has no slices.
- C# starts 4 tasks per iteration on its thread pool; words are slices of the text until a new one goes into the map. Java keeps a pool of 4 threads for the whole run; each word is a string of its own, since Java has no slices.
- Hash, on the main thread: the number of words, the number of different words, then word and count of each of the 1,000.

## Bun's own library

The web's `Worker` in place of `node:worker_threads`. It has no `workerData`, so the first message brings the shared text. The rest is the same code.
