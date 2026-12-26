// Turns the raw results of one machine into its RESULTS.md, and into the dashboard's data.
// Usage: [MACHINE=name] bun bench/report.ts
import { existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs'
import { type Project, type Variant, PROJECTS, VARIANTS, variantsOf } from '../suite/variants.ts'
import { MACHINE, RESULTS, ROOT } from './machine.ts'

type Row = Record<string, any>
/** Complete runs only: density is the last benchmark of a run. */
const runs = existsSync(RESULTS) ? readdirSync(RESULTS).filter((name) => /^run-\d+$/.test(name) && existsSync(`${RESULTS}/${name}/density.json`)).sort() : []
/** One directory per run of the benchmarks. A machine that ran them once keeps the results in its own directory. */
const DIRECTORIES = runs.length === 0 ? [RESULTS] : runs.map((name) => `${RESULTS}/${name}`)
const load = (name: string): Row[] =>
  DIRECTORIES.flatMap((directory, i) => {
    const path = `${directory}/${name}.json`
    const rows: Row[] = existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : []
    return rows.map((row) => ({ ...row, from: i + 1 }))
  })

const NAMES: Record<Variant, string> = {
  node: 'Node', bun: 'Bun JIT', 'bun-aot': 'bun compile', 'bun-std': 'Bun JIT, own library', 'bun-std-aot': 'bun compile, own library', go: 'Go', rust: 'Rust', haskell: 'Haskell',
  ocaml: 'OCaml', csharp: 'C#', 'csharp-aot': 'C# native', java: 'Java', 'java-aot': 'Java native', arnie: 'Arnie',
}
const batchRows = load('batch')
/** What has been measured so far. */
const ALL = VARIANTS.filter((variant) => batchRows.some((row) => row.variant === variant))
const HEADERS = ALL.map((variant) => NAMES[variant])

function median(values: number[]): number {
  const sorted = values.toSorted((a, b) => a - b)
  const mid = sorted.length >> 1
  return sorted.length % 2 === 1 ? sorted[mid]! : (sorted[mid - 1]! + sorted[mid]!) / 2
}
const average = (values: number[]) => values.reduce((sum, v) => sum + v, 0) / values.length
/** The median over the repetitions of each run, averaged over the runs. */
const typical = (rows: Row[], of: (row: Row) => number) => average([...Map.groupBy(rows, (row) => row.from).values()].map((some) => median(some.map(of))))
const geomean = (values: number[]) => Math.exp(values.reduce((sum, v) => sum + Math.log(v), 0) / values.length)
const mb = (kb: number) => kb / 1024
const show = (n: number) => (!Number.isFinite(n) ? '-' : n >= 1000 ? Math.round(n).toLocaleString('en-GB') : n >= 100 ? n.toFixed(0) : n >= 10 ? n.toFixed(1) : n.toFixed(2))

/** Half the distance between the quartiles, as a share of the median: how much repetitions disagree. */
function spread(values: number[]): number {
  const sorted = values.toSorted((a, b) => a - b)
  const at = (q: number) => sorted[Math.min(sorted.length - 1, Math.floor(q * sorted.length))]!
  return (at(0.75) - at(0.25)) / 2 / median(values)
}

function table(headers: string[], rows: string[][]): string {
  return [headers, headers.map((_, i) => (i === 0 ? '---' : '---:')), ...rows].map((cells) => `| ${cells.join(' | ')} |`).join('\n')
}

type Numbers = Record<Variant, number | null>
type Measure = { section: string; metric: string; item: string; best: 'low' | 'high' } & Numbers
const measures: Measure[] = []
/** Each variant against Rust, for the dashboard. */
const ranking: Row[] = []

const sections: string[] = []
function section(title: string, ...body: string[]): void {
  sections.push(`## ${title}\n\n${body.join('\n\n')}`)
  for (const measure of measures) measure.section ||= title
}

/** One row per key, one column per variant, the lowest or highest value in bold. */
function byVariant(metric: string, rows: Row[], key: (row: Row) => string, value: (row: Row) => number, best: 'low' | 'high'): string[][] {
  return [...new Set(rows.map(key))].map((name) => {
    const cells = ALL.map((variant) => {
      return typical(rows.filter((row) => key(row) === name && row.variant === variant), value)
    })
    const known = cells.filter(Number.isFinite)
    const numbers = Object.fromEntries(ALL.map((variant, i) => [variant, Number.isFinite(cells[i]) ? cells[i] : null])) as Numbers
    measures.push({ section: '', metric, item: name, best, ...numbers })
    const winner = best === 'low' ? Math.min(...known) : Math.max(...known)
    return [name, ...cells.map((cell) => (cell === winner ? `**${show(cell)}**` : show(cell)))]
  })
}

const steady = (row: Row) => median(row.iterationsMs.slice(row.iterationsMs.length >> 1))
const cpu = (row: Row) => row.userMs + row.sysMs

/** What Bun's own library changes, and how much two runs of the same code differ. */
function stdSection(value: (id: string, variant: Variant, of: (row: Row) => number) => number): void {
  const pairs = [['bun', 'bun-std'], ['bun-aot', 'bun-std-aot']] as const
  const ratio = (id: string, [before, after]: (typeof pairs)[number]) => value(id, after, steady) / value(id, before, steady)
  const measured = PROJECTS.filter((p) => pairs.every((pair) => Number.isFinite(ratio(p.id, pair))))
  const [changed, unchanged] = [measured.filter((p) => p.std !== undefined), measured.filter((p) => p.std === undefined)]
  if (changed.length === 0 || unchanged.length === 0) return
  const differences = unchanged.flatMap((p) => pairs.map((pair) => Math.abs(ratio(p.id, pair) - 1)))
  section("Bun's own library", `Steady iteration in ms, before and after replacing packages and hand-written code. The other ${unchanged.length} projects have nothing to replace and run the same code twice; those pairs differ by ${(median(differences) * 100).toFixed(1)}% in the median and ${(Math.max(...differences) * 100).toFixed(0)}% at most.`,
    table(['Project', 'Uses', 'Result', NAMES.bun, NAMES['bun-std'], 'Ratio', NAMES['bun-aot'], NAMES['bun-std-aot'], 'Ratio'],
      changed.map((p) => [p.id, p.std!.uses, p.std!.answer === 'same' ? 'the same' : 'its own', ...pairs.flatMap((pair) => [...pair.map((variant) => show(value(p.id, variant, steady))), show(ratio(p.id, pair))])])))
}

function batchSections(): void {
  const rows = batchRows
  if (rows.length === 0) return
  const cli = new Set(PROJECTS.filter((p) => p.kind === 'cli').map((p) => p.id))
  const timed = rows.filter((row) => !cli.has(row.project))
  const project = (row: Row) => row.project

  const value = (id: string, variant: Variant, of: (row: Row) => number) => typical(timed.filter((row) => row.project === id && row.variant === variant), of)
  const metrics: [string, (row: Row) => number][] = [
    ['Steady iteration', steady],
    ['First iteration', (row) => row.iterationsMs[0]],
    ['Whole run, wall', (row) => row.wallMs],
    ['Whole run, CPU', cpu],
    ['Peak memory', (row) => row.maxRssKb],
  ]
  const complete = PROJECTS.filter((p) => p.kind !== 'js-only' && ALL.every((variant) => !variantsOf(p).includes(variant) || Number.isFinite(value(p.id, variant, steady))))
  /** Over the projects that the language can express. */
  const ratio = (projects: Project[], variant: Variant, base: Variant, of: (row: Row) => number) =>
    geomean(projects.filter((p) => variantsOf(p).includes(variant)).map((p) => value(p.id, variant, of) / value(p.id, base, of)))
  const ratios = (projects: Project[], base: Variant) =>
    table([`Geometric mean over ${projects.length} projects, ${NAMES[base]} = 1`, ...HEADERS],
      metrics.map(([name, of]) => [name, ...ALL.map((variant) => show(ratio(projects, variant, base, of)))]))
  // Until the std variants are measured, the projects they turn native are projects like the others.
  const native = ALL.includes('bun-std') ? complete.filter((p) => p.std?.native) : []
  const written = complete.filter((p) => !native.includes(p))
  const missing = ALL.map((variant) => ({ variant, count: written.filter((p) => !variantsOf(p).includes(variant)).length })).filter(({ count }) => count > 0)
  section('Batch projects: summary', ['Lower is better.', ...missing.map(({ variant, count }) => `${NAMES[variant]} can't express ${count} of the projects; its column is over the others.`)].join(' '), ratios(written, 'rust'), ratios(written, 'go'),
    ...(native.length === 0 ? [] : [`Not in those: ${native.length} projects where Bun's own library does most of the work, in native code.`, ratios(native, 'rust')]))
  if (ALL.includes('bun-std')) stdSection(value)
  for (const variant of ALL) {
    const [steadyRatio, firstRatio, , cpuRatio, memoryRatio] = metrics.map(([, of]) => ratio(written, variant, 'rust', of))
    const each = written.filter((p) => variantsOf(p).includes(variant)).map((p) => value(p.id, variant, steady) / value(p.id, 'rust', steady)).sort((a, b) => a - b)
    ranking.push({ variant, name: NAMES[variant], projects: each.length, steady: steadyRatio, first: firstRatio, cpu: cpuRatio, memory: memoryRatio, low: each[Math.floor(each.length / 4)], high: each[Math.floor((each.length * 3) / 4)] })
  }

  section('Batch projects: steady state', 'Median time of one iteration over the second half of the run, in ms.', table(['Project', ...HEADERS], byVariant('Project', timed, project, steady, 'low')))
  section('Batch projects: first iteration', 'What the first unit of work costs in a fresh process, in ms.', table(['Project', ...HEADERS], byVariant('Project', timed, project, (row) => row.iterationsMs[0], 'low')))
  section('Batch projects: peak memory', 'Peak resident memory in MB.', table(['Project', ...HEADERS], byVariant('Project', timed, project, (row) => mb(row.maxRssKb), 'low')))
  section('Batch projects: CPU time', 'User plus system time of the whole process in ms, compiler and garbage collector threads included.', table(['Project', ...HEADERS], byVariant('Project', timed, project, cpu, 'low')))

  const short = rows.filter((row) => cli.has(row.project))
  section('Command-line tools', 'Wall time from spawn to exit in ms, then peak memory in MB.', table(['Wall ms', ...HEADERS], byVariant('Wall ms', short, project, (row) => row.wallMs, 'low')), table(['Peak memory MB', ...HEADERS], byVariant('Peak memory MB', short, project, (row) => mb(row.maxRssKb), 'low')))

  const noisy = [...new Set(timed.map(project))].flatMap((id) => ALL.map((variant) => ({ id, variant, values: timed.filter((r) => r.project === id && r.variant === variant).map(steady) })))
    .filter(({ values }) => values.length > 2)
  const worst = noisy.map((n) => ({ ...n, by: spread(n.values) })).filter((n) => n.by > 0.08).sort((a, b) => b.by - a.by)
  const outside = Map.groupBy(rows.filter((row) => row.outside !== undefined), (row) => row.from)
  const calm = [...outside].map(([run, some]) => {
    const cores = some.map((row) => row.outside as number).sort((a, b) => a - b)
    return `${runs.length === 0 ? '' : `Run ${run}: `}Other programs on the Mac kept ${median(cores).toFixed(1)} cores busy during the median measurement, at most ${cores[Math.floor(cores.length * 0.9)].toFixed(1)} in nine out of ten.`
  })
  section('Noise', ...calm, worst.length === 0 ? 'No batch result varies by more than 8% between repetitions.' : `${worst.length} of ${noisy.length} batch results vary by more than 8% between repetitions. The worst: ${worst.slice(0, 10).map((n) => `${n.id}/${n.variant} (${(n.by * 100).toFixed(0)}%)`).join(', ')}.`)
}

function coldStartSection(): void {
  const rows = load('coldstart')
  if (rows.length === 0) return
  const service = (row: Row) => row.service
  // The first start of each batch reads the executable from disk; the others find it in the page cache.
  section('Cold start', 'Milliseconds from spawn to the first 200. First with the executable already in the page cache, then the first start after the container came up.',
    table(['Later starts, ms', ...HEADERS], byVariant('Later starts, ms', rows, service, (row) => median(row.readyMs.slice(1)), 'low')),
    table(['First start, ms', ...HEADERS], byVariant('First start, ms', rows, service, (row) => row.readyMs[0], 'low')))
}

function exchangeSections(): void {
  const rows = load('exchange')
  if (rows.length === 0) return
  const scenario = (row: Row) => row.scenario
  for (const cores of [1, 4]) {
    const some = rows.filter((row) => row.cores === cores)
    if (some.length === 0) continue
    section(`Exchange on ${cores} core${cores > 1 ? 's' : ''}`,
      `HTTP and Postgres, 64 connections, closed loop.${cores > 1 ? ' Node and Bun run one process per core.' : ''} Requests per second, CPU milliseconds per 1000 requests, p99 in ms, memory in MB (private pages, then file-backed) after the scenario.`,
      table(['Requests/s', ...HEADERS], byVariant('Requests/s', some, scenario, (row) => row.rps, 'high')),
      table(['CPU ms per 1000', ...HEADERS], byVariant('CPU ms per 1000', some, scenario, (row) => row.cpuMsPer1000, 'low')),
      table(['p99 ms', ...HEADERS], byVariant('p99 ms', some, scenario, (row) => row.latencyUs.p99 / 1000, 'low')),
      table(['CPU cores used', ...HEADERS], byVariant('CPU cores used', some, scenario, (row) => row.cpuShare, 'low')),
      table(['Memory', ...HEADERS], [
        ...byVariant('Memory MB', some.filter((r) => r.scenario === 'healthz'), () => 'idle, private', (row) => mb(row.idle.anonKb), 'low'),
        ...byVariant('Memory MB', some, () => 'highest under load, private', (row) => mb(row.loaded.anonKb), 'low'),
        ...byVariant('Memory MB', some, () => 'under load, file-backed', (row) => mb(row.loaded.fileKb), 'low'),
      ]))
  }
}

function warmUpSection(): void {
  const rows = load('warmup')
  if (rows.length === 0) return
  const during = (from: number, to: number) => (row: Row) => row.timeline.slice(from, to).reduce((a: number, b: number) => a + b, 0)
  const windows: [string, number, number][] = [['0 to 0.5 s', 0, 5], ['0.5 to 1 s', 5, 10], ['1 to 2 s', 10, 20], ['2 to 5 s', 20, 50], ['5 to 10 s', 50, 100]]
  for (const scenario of ['mixed', 'simulate']) {
    const some = rows.filter((row) => row.scenario === scenario)
    section(`Warm-up: ${scenario}`, 'Requests per second in the first seconds of a fresh process at full load.',
      table(['Window', ...HEADERS], windows.flatMap(([name, from, to]) => byVariant('Requests/s', some, () => name, (row) => during(from, to)(row) / ((to - from) / 10), 'high'))))
  }
}

const BID_SETUPS: Record<string, string> = {
  healthy: 'Healthy DSPs, 500 requests/s',
  failing: 'Failing DSPs, 500 requests/s',
  ceiling: 'Ceiling: 800 clients, no deadline',
}

function bidSection(): void {
  const rows = load('bid')
  if (rows.length === 0) return
  // A service whose breakers opened skipped the work, so its speed says nothing.
  const [valid, invalid] = [rows.filter((r) => r.setup === 'failing' || r.answered >= 7.5), rows.filter((r) => r.setup !== 'failing' && r.answered < 7.5)]
  const key = (row: Row) => BID_SETUPS[row.setup]!
  const same = (a: Row) => (b: Row) => a.setup === b.setup && a.variant === b.variant
  const left = VARIANTS.flatMap((variant) => Object.keys(BID_SETUPS).map((setup): Row => ({ setup, variant }))).filter((r) => invalid.some(same(r)))
    .map((r) => `${NAMES[r.variant as Variant]} in ${invalid.filter(same(r)).length} of ${rows.filter(same(r)).length} repetitions (${r.setup})`)
  section('Bid fan-out', `Eight DSPs per request, 50 ms deadline, one core.${left.length === 0 ? '' : ` Left out, because breakers opened: ${left.join(', ')}.`}`,
    table(['Requests/s', ...HEADERS], byVariant('Requests/s', valid.filter((r) => r.setup === 'ceiling'), key, (row) => row.rps, 'high')),
    table(['CPU ms per 1000', ...HEADERS], byVariant('CPU ms per 1000', valid, key, (row) => row.cpuMsPer1000, 'low')),
    table(['p50 ms', ...HEADERS], byVariant('p50 ms', valid, key, (row) => row.latencyUs.p50 / 1000, 'low')),
    table(['p99 ms', ...HEADERS], byVariant('p99 ms', valid, key, (row) => row.latencyUs.p99 / 1000, 'low')),
    table(['DSPs that answered, of 8', ...HEADERS], byVariant('DSPs that answered, of 8', valid, key, (row) => row.answered, 'high')),
    table(['Private memory MB', ...HEADERS], byVariant('Private memory MB', valid, key, (row) => mb(row.memory.anonKb), 'low')))
}

function pushSection(): void {
  const rows = load('push')
  if (rows.length === 0) return
  const kind = (row: Row) => (row.kind === 'ws' ? 'WebSocket' : 'Server-sent events')
  section('Idle connections', `${rows[0]!.count.toLocaleString('en-GB')} open connections on one core.`,
    table(['KB per connection', ...HEADERS], byVariant('KB per connection', rows, kind, (row) => (row.held.anonKb - row.empty.anonKb) / row.count, 'low')),
    table(['Private memory with all open, MB', ...HEADERS], byVariant('Private memory with all open, MB', rows, kind, (row) => mb(row.held.anonKb), 'low')),
    table(['CPU ms for 5,000 heartbeats in 10 s', ...HEADERS], byVariant('CPU ms for 5,000 heartbeats in 10 s', rows.filter((r) => r.kind === 'ws'), kind, (row) => row.heartbeatCpuMs, 'low')),
    table(['Broadcast to last receiver, ms', ...HEADERS], byVariant('Broadcast to last receiver, ms', rows, kind, (row) => median(row.lastReceiverMs), 'low')))
}

function densitySection(): void {
  const rows = load('density')
  if (rows.length === 0) return
  const total = (m: Row) => mb(m.anonKb + m.fileKb)
  const labels: Record<string, string> = { same: '20 copies of one program', different: '20 different programs', shared: '20 different programs, one shared Bun' }
  const setup = (row: Row) => labels[row.setup]!
  section('Many small services', 'Memory of all 20 processes together in MB, shared pages counted once.',
    table(['Idle', ...HEADERS], byVariant('Idle', rows, setup, (row) => total(row.idle), 'low')),
    table(['After some traffic', ...HEADERS], byVariant('After some traffic', rows, setup, (row) => total(row.used), 'low')),
    table(['Idle CPU, ms per second', ...HEADERS], byVariant('Idle CPU, ms per second', rows, setup, (row) => row.idleCpuMsPerSecond, 'low')))
}

const EXECUTABLE = ALL.filter((variant) => !['node', 'bun', 'bun-std', 'csharp', 'java'].includes(variant))

const LANGUAGES = [
  ['TypeScript', 'ts', '.ts'], ['Go', 'go', '.go'], ['Rust', 'rust', '.rs'], ['Haskell', 'haskell', '.hs'],
  ['OCaml', 'ocaml', '.ml'], ['C#', 'csharp', '.cs'], ['Java', 'java', '.java'], ['Arnie', 'arnie', '.arn'],
] as const

function sizeSection(): void {
  const lines = (directory: string, extension: string): number => {
    if (!existsSync(directory)) return 0
    return readdirSync(directory, { recursive: true, encoding: 'utf8' })
      .filter((file) => file.endsWith(extension) && !file.includes('node_modules'))
      .reduce((sum, file) => sum + readFileSync(`${directory}/${file}`, 'utf8').split('\n').filter((line) => line.trim() !== '').length, 0)
  }
  const size = (path: string) => (existsSync(path) ? (statSync(path).size / 1e6).toFixed(1) : '-')
  const suite = PROJECTS.filter((p) => p.kind !== 'js-only' && p.id !== 'lib-check').map((p) => p.id)
  section('Size', 'Non-blank lines of code, then executables in MB. Node and Bun JIT also need their runtime, of 130 MB and 90 MB or so; C# and Java theirs.',
    table(['Lines of code', ...LANGUAGES.map(([name]) => name)], [
      ['suite, without the lib', ...LANGUAGES.map(([, dir, ext]) => show(suite.reduce((sum, id) => sum + lines(`${ROOT}/suite/${id}/${dir}`, ext), 0)))],
      ['exchange', ...LANGUAGES.map(([, dir, ext]) => { const n = lines(`${ROOT}/exchange/${dir}`, ext); return n === 0 ? '-' : show(n) })],
    ]),
    table(['Executable, MB', ...EXECUTABLE.map((variant) => NAMES[variant])], ['exchange', 'servers/bid', 'servers/tiny', 'inv-filter'].map((id) => [id, ...EXECUTABLE.map((variant) => size(`${ROOT}/out/${id}/${variant}`))])))
}

batchSections()
coldStartSection()
exchangeSections()
warmUpSection()
bidSection()
pushSection()
densitySection()
sizeSection()
const machinePath = `${DIRECTORIES[0]}/machine.json`
const machine: Row | undefined = existsSync(machinePath) ? JSON.parse(readFileSync(machinePath, 'utf8')) : undefined
const where = machine === undefined ? '' : ` Measured on ${machine.cpu} with ${machine.cores} cores and ${machine.memoryGb} GB, in a Docker VM with ${machine.vmCpus} CPUs and ${machine.vmMemoryGb} GB.`
mkdirSync(RESULTS, { recursive: true })
writeFileSync(`${RESULTS}/RESULTS.md`, `# Results: ${MACHINE}\n\nGenerated by \`bun bench/report.ts\` from the raw results beside it.${where} ${runs.length > 1 ? `Averages of ${runs.length} runs; a run counts with the median of its repetitions.` : 'Medians over all repetitions.'} The best value in each row is bold.\n\n${sections.join('\n\n')}\n`)

/** Data for the dashboard: every project with the one number that sums it up, where lower is always better. */
function dashboard(): void {
  const services: { id: string; area: string; title: string; check: string; measure: string; from: [section: string, metric: string, item: string] }[] = [
    { id: 'exchange', area: 'Whole application', title: 'Prediction market: HTTP, Postgres, matching engine', check: 'exchange', measure: 'CPU ms per 1,000 requests', from: ['Exchange on 1 core', 'CPU ms per 1000', 'mixed'] },
    { id: 'bid-good', area: 'Bid fan-out', title: 'Eight healthy DSPs per request, 50 ms deadline', check: 'servers', measure: 'CPU ms per 1,000 requests', from: ['Bid fan-out', 'CPU ms per 1000', BID_SETUPS.healthy!] },
    { id: 'bid-failing', area: 'Bid fan-out', title: 'The same with slow, broken and hanging DSPs', check: 'servers', measure: 'CPU ms per 1,000 requests', from: ['Bid fan-out', 'CPU ms per 1000', BID_SETUPS.failing!] },
    { id: 'push-ws', area: 'Idle connections', title: '5,000 open WebSockets', check: 'servers', measure: 'KB per connection', from: ['Idle connections', 'KB per connection', 'WebSocket'] },
    { id: 'push-sse', area: 'Idle connections', title: '5,000 open server-sent event streams', check: 'servers', measure: 'KB per connection', from: ['Idle connections', 'KB per connection', 'Server-sent events'] },
    { id: 'density-same', area: 'Many small services', title: '20 copies of one service', check: 'servers', measure: 'MB for all 20, idle', from: ['Many small services', 'Idle', '20 copies of one program'] },
    { id: 'density-different', area: 'Many small services', title: '20 different services', check: 'servers', measure: 'MB for all 20, idle', from: ['Many small services', 'Idle', '20 different programs'] },
  ]
  const AREAS: Record<string, string> = { inv: 'Inventory', ssp: 'Selling', sched: 'Scheduling', cons: 'Constraints', dyn: 'Dynamic content', cli: 'Command line', json: 'JSON', bin: 'Bytes and encoding', mem: 'In memory', lang: 'Language features', algo: 'Algorithms', npm: 'npm packages', num: 'Numeric', par: 'Parallel' }
  const check = (id: string): Row | undefined => {
    const path = `${ROOT}/out/checks/${id}.json`
    return existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : undefined
  }
  const status = (outcome: Row | undefined) => (outcome === undefined ? 'Being built' : outcome.ok ? 'Same answer' : 'Fails its check')
  const none = Object.fromEntries(VARIANTS.map((variant) => [variant, null])) as Numbers
  const numbers = (section: string, metric: string, item: string): Numbers | undefined => {
    const found = measures.find((m) => m.section === section && m.metric === metric && m.item === item)
    return found && ({ ...none, ...Object.fromEntries(ALL.map((variant) => [variant, found[variant]])) } as Numbers)
  }
  /** Fewer than three repetitions is a trial of the driver, not a benchmark. */
  const benchmarked = (file: string) => new Set(load(file).map((row) => row.rep)).size >= 3
  const FILES: Record<string, string> = { exchange: 'exchange', bid: 'bid', push: 'push', density: 'density' }

  const rows = [
    ...services.map(({ from, check: name, ...rest }) => {
      const found = numbers(...from)
      const basis = found === undefined ? 'None yet' : benchmarked(FILES[rest.id.split('-')[0]!]!) ? 'Benchmark' : 'Trial'
      return { ...rest, uses: null, native: false, status: status(check(name)), basis, ...(found ?? none) }
    }),
    ...PROJECTS.filter((p) => p.id !== 'lib-check').map(({ id, title, kind, std }) => {
      const outcome = check(id)
      const found = numbers(...((kind === 'cli' ? ['Command-line tools', 'Wall ms', id] : ['Batch projects: steady state', 'Project', id]) as [string, string, string]))
      const trial = outcome?.ok ? { ...none, ...outcome.ms } : none
      return {
        id, area: AREAS[id.split('-')[0]!]!, title, uses: std?.uses ?? null, native: std?.native ?? false, measure: kind === 'cli' ? 'ms, start to exit' : 'ms per round',
        status: status(outcome), basis: found && benchmarked('batch') ? 'Benchmark' : trial.rust !== null || trial.node !== null ? 'Trial' : 'None yet', ...(found ?? trial),
      }
    }),
  ]
  const meta = [{ label: 'bench/report.ts', value: readFileSync(import.meta.path, 'utf8'), type: 'code', lang: 'typescript' }]
  const HIDE = new Set(['Batch projects: steady state', 'Batch projects: first iteration', 'Batch projects: peak memory', 'Batch projects: CPU time'])
  const extra = measures.filter((m) => !HIDE.has(m.section)).map((m) => ({ key: `${m.section} | ${m.metric} | ${m.item}`, ...m }))
  mkdirSync(`${ROOT}/out/dashboard`, { recursive: true })
  writeFileSync(`${ROOT}/out/dashboard/projects.json`, JSON.stringify({ rows, meta }))
  writeFileSync(`${ROOT}/out/dashboard/measures.json`, JSON.stringify({ rows: extra, meta }))
  writeFileSync(`${ROOT}/out/dashboard/ranking.json`, JSON.stringify({ rows: ranking, meta }))
  const count = (key: 'status' | 'basis', value: string) => rows.filter((row) => row[key] === value).length
  console.log(`dashboard: ${rows.length} projects, ${count('status', 'Same answer')} agree, ${count('status', 'Fails its check')} fail, ${count('basis', 'Benchmark')} benchmarked, ${extra.length} other measures`)
}
dashboard()
const summary = sections.find((text) => text.startsWith('## Batch projects: summary'))
if (summary !== undefined) console.log(`\n${summary}\n`)
console.log(`results/${MACHINE}/RESULTS.md: ${sections.length} sections`)
