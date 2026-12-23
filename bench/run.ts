// Drives every benchmark from the host and writes raw results to results/<machine>/<name>.json.
// Usage: bun bench/run.ts <batch|coldstart|exchange|warmup|bid|push|density> [--reps=N] [project or bid setup ...]
//
// Pinning, on the virtual CPUs of the Docker VM: the program under test gets CPU 0 (or 0-3 where a benchmark says
// so), Postgres and the load share the rest. With 10 that is 4-6 for Postgres, 7-9 for load and fake DSPs. Repetitions are interleaved and rotate the variants, so that a
// slow minute on the host hits all of them.
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { type Variant, commandOf, findProjects, variantsOf } from '../suite/variants.ts'
import { RESULTS, ROOT, describeMachine } from './machine.ts'

const ALL: Variant[] = ['node', 'bun', 'bun-aot', 'go', 'rust']
const DATABASE = 'postgres://postgres:5head@5head-db:5432'

const [benchmark, ...rest] = process.argv.slice(2)
const names = rest.filter((arg) => !arg.startsWith('--'))
const repsFlag = rest.find((arg) => arg.startsWith('--reps='))
const reps = (fallback: number) => (repsFlag === undefined ? fallback : Number(repsFlag.slice(7)))

async function sh(...command: string[]): Promise<string> {
  const child = Bun.spawn(command, { cwd: ROOT, stdout: 'pipe', stderr: 'pipe' })
  const [stdout, stderr, code] = await Promise.all([
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
    child.exited,
  ])
  if (code !== 0) throw new Error(`${command.join(' ')}\n${stdout}${stderr}`)
  return stdout.trim()
}

const [version, cpuCount, memory] = (await sh('docker', 'info', '--format', '{{.ServerVersion}} {{.NCPU}} {{.MemTotal}}')).split(' ')
const vcpus = Number(cpuCount)
if (vcpus < 8) throw new Error(`Docker has ${vcpus} CPUs. The pinning needs 8 or more: Docker Desktop, Settings, Resources.`)
const firstLoad = 4 + ((vcpus - 4) >> 1)
const CPUS = { postgres: `4-${firstLoad - 1}`, load: `${firstLoad}-${vcpus - 1}`, bidLoad: `${firstLoad}`, dsps: `${firstLoad + 1}-${vcpus - 1}` }

const inside = (container: string, ...command: string[]) => sh('docker', 'exec', container, ...command)
const bench = async (container: string, ...args: string[]) => JSON.parse(await inside(container, '/repo/out/bench', ...args))

type Options = { cpus: string; env?: Record<string, string>; flags?: string[] }

/** A container named 5head-<name>, gone when `use` returns. Without a command it idles, for `docker exec`. */
async function withContainer<T>(name: string, options: Options, command: string[], use: (container: string) => Promise<T>): Promise<T> {
  const container = `5head-${name}`
  await sh('docker', 'rm', '-f', container).catch(() => '')
  const env = Object.entries(options.env ?? {}).flatMap(([key, value]) => ['-e', `${key}=${value}`])
  await sh('docker', 'run', '-d', '--init', '--name', container, '--network', '5head', '--cpuset-cpus', options.cpus,
    '--ulimit', 'nofile=65536:65536', ...(options.flags ?? []), '-v', '5head-artefacts:/repo:ro', ...env, '5head', ...(command.length > 0 ? command : ['sleep', 'infinity']))
  try {
    return await use(container)
  } catch (error) {
    throw new Error(`${error instanceof Error ? error.message : error}\n${await sh('docker', 'logs', '--tail', '20', container)}`)
  } finally {
    await sh('docker', 'rm', '-f', container)
  }
}

/** CPU milliseconds the container has used so far. */
async function cpuMs(container: string): Promise<number> {
  const stat = await inside(container, 'cat', '/sys/fs/cgroup/cpu.stat')
  return Number(/^usage_usec (\d+)/m.exec(stat)![1]) / 1000
}

async function waitHealthy(addr: string): Promise<void> {
  await bench('5head-load', 'load', addr, 'healthz', '1', '0')
}

const rotate = <T>(items: T[], by: number): T[] => items.map((_, i) => items[(i + by) % items.length]!)

function serverCommand(directory: string, variant: Variant): string[] {
  if (variant === 'node') return ['node', `/repo/out/${directory}/node.mjs`]
  if (variant === 'bun') return ['bun', `/repo/out/${directory}/bun.js`]
  return [`/repo/out/${directory}/${variant}`]
}

/** Renamed when the benchmark is complete, so that a run cut short never passes for a result. */
const PARTIAL = `${RESULTS}/${benchmark}.partial`
const results: object[] = []
const save = () => writeFileSync(PARTIAL, `[\n${results.map((r) => JSON.stringify(r)).join(',\n')}\n]\n`)
function record(result: object): void {
  results.push(result)
  save()
}

const log = (...parts: (string | number)[]) => console.log(parts.join('  '))

/** Keeps earlier results: without names it runs only the projects that have none, with names it replaces those. */
async function batch(): Promise<void> {
  const path = `${RESULTS}/batch.json`
  const earlier: { project: string }[] = existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : []
  const measured = new Set(earlier.map((r) => r.project))
  const projects = findProjects(names).filter((p) => p.id !== 'lib-check' && (names.length > 0 || !measured.has(p.id)))
  results.push(...earlier.filter((r) => !projects.some((p) => p.id === r.project)))
  log(`batch: ${projects.length} projects to run, ${measured.size} measured before`)
  for (let rep = 0; rep < reps(5); rep++) {
    for (const project of projects) {
      const cpus = project.kind === 'parallel' ? '0-3' : '0'
      await withContainer(`batch-${cpus === '0' ? 1 : 4}`, { cpus }, [], async (container) => {
        for (const variant of rotate(variantsOf(project), rep)) {
          // A CLI lives for milliseconds, so one repetition is ten runs.
          for (let run = 0; run < (project.kind === 'cli' ? 10 : 1); run++) {
            const { stdout, ...usage } = await bench(container, 'exec', ...commandOf(project, variant).map((arg) => arg.replace(/^(suite|out)\//, '/repo/$1/')))
            const timing = project.kind === 'cli' ? { checksum: Bun.hash(stdout).toString(16) } : JSON.parse(stdout)
            record({ project: project.id, variant, rep, run, ...usage, ...timing })
          }
        }
      })
    }
    log(`batch: repetition ${rep + 1} done`)
  }
}

async function coldStart(): Promise<void> {
  const services = { tiny: 'servers/tiny', exchange: 'exchange' }
  for (let rep = 0; rep < reps(5); rep++) {
    for (const [service, directory] of Object.entries(services)) {
      for (const variant of rotate(ALL, rep)) {
        const env = { PORT: '8080', AUTH_SECRET: 'secret', DATABASE_URL: `${DATABASE}/seed` }
        const { readyMs } = await withContainer('cold', { cpus: '0', env }, [], (c) => bench(c, 'coldstart', '10', ...serverCommand(directory, variant)))
        record({ service, variant, rep, readyMs })
      }
    }
    log(`cold start: repetition ${rep + 1} done`)
  }
}

const EXCHANGE_SCENARIOS = ['healthz', 'market', 'list', 'portfolio', 'analytics', 'simulate', 'csv', 'order', 'mixed']

async function withExchange<T>(variant: Variant, cpus: string, processes: number, use: (container: string) => Promise<T>): Promise<T> {
  await sh('docker', 'exec', '5head-db', 'psql', '-q', '-U', 'postgres', '-c', 'DROP DATABASE IF EXISTS bench WITH (FORCE)', '-c', 'CREATE DATABASE bench TEMPLATE seed')
  // One pool of 16 in total, however many processes share it.
  const env = { AUTH_SECRET: 'secret', DATABASE_URL: `${DATABASE}/bench`, POOL_SIZE: String(16 / processes) }
  const command = serverCommand('exchange', variant)
  const copies = ['sh', '-c', `for i in $(seq ${processes}); do ${command.join(' ')} & done; wait`]
  return withContainer('app', { cpus, env }, processes === 1 ? command : copies, async (container) => {
    await waitHealthy(`${container}:8080`)
    return use(container)
  })
}

async function measure(container: string, scenario: string, connections: number, seconds: number, rate?: number) {
  const before = await cpuMs(container)
  const load = await bench('5head-load', 'load', `${container}:8080`, scenario, String(connections), String(seconds), ...(rate === undefined ? [] : [String(rate)]))
  const cpu = (await cpuMs(container)) - before
  if (load.errors > 0) log(`${container} ${scenario}: ${load.errors} errors, last: ${load.lastError}`)
  return { ...load, cpuMsPer1000: (cpu / load.requests) * 1000, cpuShare: cpu / 1000 / load.seconds }
}

async function exchange(): Promise<void> {
  const setups = [
    { cpus: '0', cores: 1 },
    { cpus: '0-3', cores: 4 },
  ]
  for (let rep = 0; rep < reps(3); rep++) {
    for (const { cpus, cores } of setups) {
      for (const variant of rotate(ALL, rep)) {
        // JavaScript scales over cores by running one process on each.
        const processes = cores > 1 && ['node', 'bun', 'bun-aot'].includes(variant) ? cores : 1
        await withExchange(variant, cpus, processes, async (container) => {
          const idle = await bench(container, 'memory')
          await measure(container, 'mixed', 64, 4)
          for (const scenario of cores === 1 ? EXCHANGE_SCENARIOS : ['healthz', 'market', 'analytics', 'simulate', 'mixed']) {
            const { timeline: _, bidCounters: __, ...result } = await measure(container, scenario, 64, 5)
            record({ cores, variant, rep, scenario, ...result, idle, loaded: await bench(container, 'memory') })
          }
        })
        log(`exchange: repetition ${rep + 1}, ${cores} core(s), ${variant} done`)
      }
    }
  }
}

async function warmUp(): Promise<void> {
  for (let rep = 0; rep < reps(5); rep++) {
    for (const variant of rotate(ALL, rep)) {
      for (const scenario of ['mixed', 'simulate']) {
        await sh('docker', 'exec', '5head-db', 'psql', '-q', '-U', 'postgres', '-c', 'DROP DATABASE IF EXISTS bench WITH (FORCE)', '-c', 'CREATE DATABASE bench TEMPLATE seed')
        const env = { AUTH_SECRET: 'secret', DATABASE_URL: `${DATABASE}/bench` }
        await withContainer('app', { cpus: '0', env }, serverCommand('exchange', variant), async (container) => {
          const { timeline } = await bench('5head-load', 'load', `${container}:8080`, scenario, '64', '10')
          record({ variant, rep, scenario, timeline })
        })
      }
    }
    log(`warm-up: repetition ${rep + 1} done`)
  }
}

async function bid(): Promise<void> {
  // A service whose breakers are open answers very fast without doing any work. So the deadline is tested at a fixed
  // rate that every runtime can keep up with, and the ceiling with a deadline that nothing misses.
  const setups = [
    { setup: 'healthy', mode: 'good', connections: 100, rate: 500, deadlineMs: 50 },
    { setup: 'failing', mode: 'failing', connections: 100, rate: 500, deadlineMs: 50 },
    { setup: 'ceiling', mode: 'good', connections: 800, rate: undefined, deadlineMs: 5000 },
  ]
  for (let rep = 0; rep < reps(3); rep++) {
    for (const { setup, mode, connections, rate, deadlineMs } of setups) {
      if (names.length > 0 && !names.includes(setup)) continue
      // Every DSP has a host of its own, as connection pools have limits per host.
      const hosts = Array.from({ length: 8 }, (_, i) => `dsp${i}`)
      const flags = ['--sysctl', 'net.core.somaxconn=65535', ...hosts.flatMap((host) => ['--network-alias', host])]
      await withContainer('dsps', { cpus: CPUS.dsps, flags }, ['/repo/out/bench', 'dsps', mode], async () => {
        const env = {
          DSPS: hosts.map((host, i) => `http://${host}:9000/${i}`).join(','),
          DEADLINE_MS: String(deadlineMs),
          // Bun's fetch makes 256 requests at a time, so the ceiling finds that limit before the CPU's. Raising it with
          // BUN_CONFIG_MAX_HTTP_REQUESTS is no help: only 64 connections are kept alive, and reopening the others uses
          // up the local ports within seconds.
        }
        for (const variant of rotate(ALL, rep)) {
          await withContainer('app', { cpus: '0', env }, serverCommand('servers/bid', variant), async (container) => {
            await waitHealthy(`${container}:8080`)
            await measure(container, 'bid', connections, 4, rate)
            const { timeline: _, bidCounters, ...result } = await measure(container, 'bid', connections, 6, rate)
            const [, bids, noBids, failures, skipped] = (bidCounters as number[]).map((n) => n / result.requests)
            const answered = bids! + noBids!
            if (setup !== 'failing' && answered < 7.5) log(`bid ${setup} ${variant}: breakers opened, only ${answered.toFixed(1)} of 8 DSPs answered`)
            record({ setup, variant, rep, ...result, answered, failures, skipped, memory: await bench(container, 'memory') })
          })
        }
      })
    }
    log(`bid: repetition ${rep + 1} done`)
  }
}

async function push(): Promise<void> {
  const count = 5000
  for (let rep = 0; rep < reps(3); rep++) {
    for (const kind of ['ws', 'sse']) {
      for (const variant of rotate(ALL, rep)) {
        await withContainer('app', { cpus: '0' }, serverCommand('servers/push', variant), async (container) => {
          await waitHealthy(`${container}:8080`)
          const empty = await bench(container, 'memory')
          const hold = Bun.spawn(['docker', 'exec', '5head-load', '/repo/out/bench', 'hold', `${container}:8080`, kind, String(count)], { stdout: 'pipe', stderr: 'inherit' })
          const result: Record<string, unknown> = { kind, count, variant, rep, empty }
          let cpu = 0
          let buffered = ''
          for await (const chunk of hold.stdout) {
            buffered += new TextDecoder().decode(chunk)
            const lines = buffered.split('\n')
            buffered = lines.pop()!
            for (const line of lines) {
              const event = JSON.parse(line)
              const now = await cpuMs(container)
              if (event.phase === 'settled') result.held = await bench(container, 'memory')
              if (event.phase === 'heartbeats') result.heartbeatCpuMs = now - cpu
              if (event.phase === 'broadcasts') {
                result.broadcastCpuMs = now - cpu
                result.lastReceiverMs = event.lastReceiverMs
              }
              cpu = await cpuMs(container)
            }
          }
          if ((await hold.exited) !== 0) throw new Error(`push ${kind} ${variant} failed`)
          record(result)
        })
      }
    }
    log(`push: repetition ${rep + 1} done`)
  }
}

async function density(): Promise<void> {
  const copies = 20
  const binary: Record<string, string> = { 'bun-aot': 'bun-aot', go: 'go', rust: 'rust' }
  // `same` runs one program 20 times. `different` gives each compiled copy a file of its own, as 20 distinct
  // services would have, so the kernel cannot share their pages; Node and Bun still share the runtime.
  // `shared` is bun compile --no-compile-runtime, where 20 distinct programs share one Bun.
  const setups: { variant: string; setup: string; start: string }[] = [
    ...ALL.map((variant) => ({ variant, setup: 'same', start: serverCommand('servers/tiny', variant).join(' ') })),
    { variant: 'node', setup: 'different', start: 'node /tmp/t$i' },
    { variant: 'bun', setup: 'different', start: 'bun /tmp/t$i' },
    ...Object.keys(binary).map((variant) => ({ variant, setup: 'different', start: '/tmp/t$i' })),
    { variant: 'bun-aot', setup: 'shared', start: 'bun --aot-program-file /tmp/t$i' },
  ]
  const source: Record<string, string> = { node: 'node.mjs', bun: 'bun.js', ...binary }
  for (let rep = 0; rep < reps(3); rep++) {
    for (const { variant, setup, start } of rotate(setups, rep * 3)) {
      const file = setup === 'shared' ? 'shared.aot' : source[variant]!
      const extension = variant === 'node' ? '.mjs' : variant === 'bun' ? '.js' : ''
      const script = setup === 'same'
        ? `for i in $(seq ${copies}); do PORT=$((8080+i)) ${start} & done; wait`
        : `for i in $(seq ${copies}); do cp /repo/out/servers/tiny/${file} /tmp/t$i${extension}; PORT=$((8080+i)) ${start}${extension} & done; wait`
      await withContainer('app', { cpus: '0-1' }, ['sh', '-c', script], async (container) => {
        for (let i = 1; i <= copies; i++) await waitHealthy(`${container}:${8080 + i}`)
        await Bun.sleep(3000)
        const idle = await bench(container, 'memory')
        const before = await cpuMs(container)
        await Bun.sleep(10_000)
        const idleCpuMsPerSecond = ((await cpuMs(container)) - before) / 10
        for (let i = 1; i <= copies; i++) await bench('5head-load', 'load', `${container}:${8080 + i}`, 'kv', '4', '1')
        await Bun.sleep(2000)
        record({ variant, setup, copies, rep, idle, idleCpuMsPerSecond, used: await bench(container, 'memory') })
      })
    }
    log(`density: repetition ${rep + 1} done`)
  }
}

const benchmarks: Record<string, () => Promise<void>> = { batch, coldstart: coldStart, exchange, warmup: warmUp, bid, push, density }
const run = benchmarks[benchmark ?? '']
if (run === undefined) throw new Error(`usage: bun bench/run.ts <${Object.keys(benchmarks).join('|')}> [--reps=N] [project ...]`)
// Executables must not run from the macOS bind mount: paging them in through it takes longer than starting most of
// them. A volume is on the VM's own disk, like the node and bun of the image.
await sh('docker', 'run', '--rm', '-v', `${ROOT}:/from:ro`, '-v', '5head-artefacts:/repo', '5head', 'sh', '-c',
  'rm -rf /repo/* && mkdir -p /repo/suite && cp -r /from/out /repo/ && cp -r /from/suite/cli-validate /repo/suite/')
await sh('docker', 'update', '--cpuset-cpus', CPUS.postgres, '5head-db')
mkdirSync(RESULTS, { recursive: true })
await withContainer('load', { cpus: benchmark === 'bid' ? CPUS.bidLoad : CPUS.load }, [], run)
const machine = describeMachine({ version: version!, cpus: vcpus, memory: Number(memory) }, await sh('git', 'rev-parse', '--short', 'HEAD'))
writeFileSync(`${RESULTS}/machine.json`, `${JSON.stringify(machine, null, 2)}\n`)
save()
renameSync(PARTIAL, `${RESULTS}/${benchmark}.json`)
