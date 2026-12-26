# Suite contract

Each project is one program written eight times: TypeScript (run by Node, Bun, and `bun compile`), Go, Rust, Haskell, OCaml, C# and Java (each run by its virtual machine and compiled ahead of time), and Arnie. Some have another version for Bun's own library. Equal checksums prove they all do the same work.

## Files

```
suite/projects.json            every project: id, kind, iterations
suite/lib/<language>        shared: harness, Rng, Hash, maths, fake inventory pool
suite/<id>/SPEC.md             what it does, the algorithm, and what each iteration hashes
suite/<id>/ts/main.ts
suite/<id>/go/main.go
suite/<id>/rust/{Cargo.toml,main.rs}
suite/<id>/haskell/Main.hs
suite/<id>/ocaml/main.ml
suite/<id>/csharp/Main.cs
suite/<id>/java/Main.java
suite/<id>/arnie/main.arn
suite/<id>/bun/main.ts         only where Bun's own library has something to offer
```

## Program shape

1. Build the input from fixed seeds. This is setup and is not timed per iteration.
2. Call the lib's `run` with a function from the iteration number to a uint32 checksum. It must do real work that varies with the iteration (derive a seed or query from it) and hash enough of the result that a wrong answer changes the checksum.
   A program whose result is text produces all its UTF-8 bytes in every iteration, but hashes only their number, and the bytes themselves (`addBytes`) when `i % 8 == 7`: hashing megabytes would hide the work, and the first round is reported on its own. Nothing else in the program may follow `i % 8`, or those rounds always see the same case.
3. `run` takes the iteration count from the first argument, times each iteration and prints one JSON line: `{"checksum":"...","iterationsMs":[...]}`.

An iteration takes 10 to 50 ms in Rust; peak memory stays under 1 GB in every runtime. Everything runs on one thread unless `kind` is `parallel`.

## Fairness

- Same algorithm, same data structures in spirit, same amount of work, same allocations where the language gives a choice.
- Write what a good engineer in that language would commit: idiomatic, typed, readable. Then stop.
- Not allowed: `unsafe`, SIMD intrinsics, custom allocators, faster hashers, GC tuning, object pools, compiler flags, or a rewrite of a hot loop because one runtime was slow at it.
- TypeScript: real types and small classes or object literals; no `any`; validate or convert what comes from `JSON.parse`. Typed arrays where the data is a numeric grid or buffer, plain arrays of objects otherwise. No runtime-specific API (`Bun.*`, native addons): one source for all three JavaScript variants.
- Go and Rust: standard library, plus serde/serde_json where JSON is involved. Two projects need what everyone uses because Rust's standard library has none: `lang-regex` the `regex` crate, `lang-async` tokio.
- Haskell: the libraries that come with GHC, `vector` with `vector-algorithms`, and `unordered-containers`; `aeson` where JSON is involved, with `scientific`, its type for numbers. `lang-regex` has `regex-tdfa`; `lang-async` and the `par-*` projects have `async`.
- OCaml: the standard library; `yojson` where JSON is involved, `re` in `lang-regex`, Eio in `lang-async`, `domainslib` in the `par-*` projects.
- C# and Java: what .NET and the JDK ship. Java has no JSON, so it uses Jackson.
- Arnie: what the language ships, and `suite/lib/arnie`.
- Never look at a benchmark result and then change only one language.

## Haskell

- Where the SPEC describes an array or buffer that changes in place, use a mutable vector in `ST`. Everything else is immutable data, as usual: `IntMap` for integer keys, `Map` or `HashMap` for others, `Text` and `ByteString` for text and bytes.
- Laziness must not move work. Setup goes through `prepared`, or the first round pays for it. In the round, take the setup through `opaque`, or GHC may see that something doesn't depend on the round and work it out only once. Where the point of a project is laziness, as in `lang-iterators`, lists are lazy sequences.
- Also not allowed: anything named `unsafe`, `INLINE`, `SPECIALISE` and `RULES` pragmas, `OPTIONS_GHC`, `MagicHash`. `check.ts` looks for them. `UNPACK` is fine for a field that is a small record itself, since Go and Rust hold those inline. The flags are in `haskell.flags`: `-O`, which is what cabal builds with, all warnings, and a few common extensions. Projects of kind `parallel` get the threaded runtime with one capability per core, as Go has by default.
- `round` rounds halves to even, and `show` writes a `Double` in Haskell's own way. Use `floor (x + 0.5)`, and format numbers as the SPEC says.
- GHC doesn't fuse `x * y + z`.

## OCaml

- Arrays, `Bytes`, `Buffer` and `Hashtbl` where the SPEC changes something in place; lists, records, variants, `Map` and `Set` elsewhere.
- **`ocamlopt` fuses `x *. y +. z` on arm64.** It doesn't once the product has a name, so give every product that is added or subtracted a `let` of its own.
- Function arguments, tuples, list elements and record fields are evaluated in no fixed order. Every random draw gets a `let` of its own.
- An `int` has 63 bits: mask 32-bit arithmetic with `land 0xffffffff`. Where all 64 bits matter use `Int64`.
- Compare with `Int.compare`, `String.equal` and so on, never with the polymorphic `compare`; `=` only on integers and characters.
- The flags are those of dune's release profile, which for this compiler (no flambda, as opam installs it) are none. Also not allowed: anything named `unsafe`, `Obj`, `external`, optimisation attributes such as `[@inline]`, `Gc` settings.

## C#

- Records and small classes; a `readonly record struct` where Go and Rust hold small values inline. LINQ where it reads better, loops where the work is.
- `StringComparer.Ordinal` in every sort and sorted collection, `CultureInfo.InvariantCulture` wherever a number becomes text or the reverse.
- `System.Text.Json` with a source-generated `JsonSerializerContext`, since native AOT has no other; `[GeneratedRegex]`.
- `csharp` is the release build run by `dotnet`, `csharp-aot` is published with `PublishAot`, both with the SDK's settings. Also not allowed: `unsafe`, `stackalloc`, `MethodImpl`, `MemoryMarshal`, `ArrayPool`, hardware intrinsics and `Vector`, GC settings, `#pragma`.

## Java

- Records, primitive arrays for numbers, the collections of `java.util`; streams where they read better, loops where the work is.
- `int` and `long` hold unsigned values as bits: `Integer.remainderUnsigned`, `>>>`, `Integer.toUnsignedLong`.
- `java` runs on the newest JDK without options. `java-aot` is GraalVM's `native-image` without options; the newest GraalVM is still based on Java 25, so the source must compile there too. What Jackson reaches by reflection is listed in `suite/<id>/java/META-INF/native-image/reachability-metadata.json`.
- Also not allowed: `Unsafe`, the foreign memory API, the vector incubator, `@SuppressWarnings`.

## Arnie

- Arnie is an experimental language whose compiler emits C. It supports macOS; the Dockerfile says what a Linux build needs. Its clock counts milliseconds, so its rounds are whole numbers.
- Everything is immutable, but `XS = list.append(XS, X)`, `list.put` and `map.put` work in place on a variable that nobody else holds. Where the SPEC changes an array in place, that is how.
- `float` operations are never fused.
- A program that the language can't express is left out, with the reason under `"without"` in `projects.json`. Slow is no reason. Neither is code that has to be longer.

## Bun's own library

`bun-std` and `bun-std-aot` are the same programs as an experienced Bun developer would write them, who takes what is built into Bun before installing or writing anything.

- `bun/` has no npm package and no `node:` import, neither itself nor through a file in `ts/`. `check.ts` makes sure of that. No `bun:ffi`, WebAssembly, `Bun.unsafe`, `bun:jsc` or runtime settings either.
- `"std"` in `projects.json` says what it uses. A project without it has nothing that Bun could replace; the two variants then run `ts/` once more, which also shows how much two runs of the same code differ.
- `"answer": "own"`: the built-in gives another valid result, such as a different escape or an equally short diff. The two variants must then agree with each other, and the SPEC says what differs.
- `"native": true`: most of the timed work happens in Bun's native code. Those projects say little about the compiler, so the report keeps them out of the overall score.
- A built-in stays, also where it is slower than the code it replaces.

## Determinism

- No clock, no locale, no hash-map iteration order in results: sort, or iterate over an array. Sort comparators must be total: finish with an id.
- Integers stay below 2^53. In TypeScript use `Math.imul`, `| 0` and `>>> 0` for 32-bit arithmetic.
- Floats are IEEE doubles, evaluated left to right as written. Use `sin`, `cos`, `exp`, `ln` from the lib, never the platform's: they differ in the last digit. `sqrt`, `floor` and `abs` are exact everywhere.
- **Go fuses `x*y + z` on arm64**, also when the product reaches the addition through a variable, a struct field or an inlined call. Wrap every product that is ever added or subtracted, where it is made: `a := float64(x * y)`. The same goes for `+=`.
- Rust's `sum::<f64>()` over nothing is `-0.0`. Fold from `0.0`.
- Rust evaluates the right side of `a[f()] = g()` first, Go and JavaScript the left. Draw random numbers in statements of their own.
- JavaScript sorts strings by UTF-16 unit, Go and Rust by byte. Keep sort keys ASCII.
- `Math.round` rounds halves up, Go and Rust away from zero. Use `floor(x + 0.5)`.

## Checking

With `--only=java,java-aot` it builds just those and compares them with Rust. `suite/lib/arnie/format.sh <id>...` formats Arnie's files.

`docker run --rm -v "$PWD:/repo" -v 5head-cache:/cache 5head bun suite/check.ts <id>...` type checks, lints, builds and runs every variant and compares checksums. It must pass, with no warnings.
