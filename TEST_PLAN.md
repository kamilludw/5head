# Test plan: run the benchmarks on an idle Mac

One script does everything: it builds all 88 projects for fourteen entries, checks that they give the same answers, runs
the benchmarks and writes a report. Start it in the evening and leave the Mac alone overnight: about two hours to
download, build and check, and eight to nine to measure. That is an estimate for an M5.

An idle Mac gives the numbers we trust. The Mac used for development is the cross-check.

## 1. Get ready

- Apple silicon with 8 cores or more. An Intel Mac works too if Docker can have 8 CPUs, but its numbers say nothing
  about Apple silicon.
- 60 GB of free disk. The programs take 15 GB, twice, as Docker gets a copy of its own; the image with all the
  compilers and its build cache take most of the rest. Step 7 gives it back.
- [Docker Desktop](https://www.docker.com/products/docker-desktop/), running. In Settings, Resources: all CPUs, and
  8 GB of memory (6 GB at least).
- Bun and the GitHub CLI. Any recent Bun will do: it only drives the run, the versions under test are in the image.

```bash
brew install oven-sh/bun/bun gh
```

Sign in to the GitHub account that owns the repository, then clone it:

```bash
gh auth login
```

```bash
gh repo clone kamilludw/5head
```

## 2. Make the Mac quiet

- Plug in the power adapter and turn Low Power Mode off.
- Close every app except the terminal and Docker Desktop. Browsers, sync clients and coding agents matter most.
- Stop other containers.
- Put it on a hard surface. A laptop that gets hot slows down half-way.
- Leave the lid open. The script keeps the Mac awake, but on battery a closed lid still puts it to sleep.

The script stops with a clear message if the power, the CPUs, the memory or other containers are wrong. It doesn't
stop for other apps, but it notices them: a measurement during which they kept more than one and a half cores busy is
repeated. That adds an hour at most to each benchmark; after that, the rest is measured as it is.

## 3. Try the checks first (optional)

Builds and checks without benchmarking, so problems show while you're still there:

```bash
cd 5head && ./run-all.sh --check-only
```

It must end with `All checks passed.`

## 4. Run

```bash
./run-all.sh
```

| Step | What must happen |
|---|---|
| Machine | No `STOP` line |
| Image and database, Build | No error. The first time downloads about 5 GB, and compiles GHC's and OCaml's libraries |
| Check | `18394/18394 checks passed`, then `ok: tiny, bid and push behave the same`, then `ok` for each project. Java compiled to native code takes the longest, half a minute for each project |
| Benchmark, seven times | Each prints a line per repetition: batch, coldstart, exchange, warmup, bid, push, density |
| Report | A summary table and the path of `RESULTS.md` |

If a check fails, stop there: numbers from programs that disagree mean nothing. Send me the output.

If it is interrupted, run the same command again. Finished benchmarks are kept and skipped. To repeat one, delete its
file in `results/<machine>/` first.

## 5. Look at the result

Open `results/<machine>/RESULTS.md`. Before you trust it:

- **Noise** says how many cores other programs used. On an idle Mac that is well below one. It then counts the results
  that vary between repetitions. A few are normal; if there are dozens, something else was running: delete
  `batch.json` and run again.
- **Exchange** and **Bid fan-out**: the run prints a line with `errors` if requests failed. There should be none,
  except in the failing-DSP case, where failed DSP calls are the point and are counted separately. A line with
  `breakers opened` means the Mac stalled for a moment: that repetition is left out of the report. If a runtime has
  no number because of it, delete `bid.json` and run again.

## 6. Send it back

Push the results on a branch of their own, and tell me when it's there:

```bash
git switch -c results-second-mac && git add results && git commit -m "Add results from a second Mac" && git push -u origin HEAD
```

The files hold timings, the CPU model, core count, memory, and macOS and Docker versions. They hold no names, serial
numbers or paths.

## 7. Clean up

Removes the containers, volumes, network and images of this project, and nothing else:

```bash
docker rm -f 5head-db; docker volume rm 5head-cache 5head-artefacts; docker network rm 5head; docker image rm 5head
```

The programs are in the clone's own `out` folder and go when you delete the clone. `docker builder prune` clears
Docker's build cache, for other projects too.
