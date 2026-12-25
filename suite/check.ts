// Type checks, lints, builds and runs projects in every variant, and compares what they print.
// Usage, inside the 5head image: bun suite/check.ts [--no-run] [--only=haskell] [id ...]
// With --only it builds that variant alone and compares it with the Rust program built earlier.
import { existsSync, mkdirSync } from 'node:fs'
import { type Project, type Variant, commandOf, findProjects, isStd, variantsOf } from './variants.ts'

const SUITE = '/repo/suite'
const flags = process.argv.slice(2).filter((arg) => arg.startsWith('--'))
const only = flags.find((flag) => flag.startsWith('--only='))?.slice(7) as Variant | undefined
const projects = findProjects(process.argv.slice(2).filter((arg) => !arg.startsWith('--')))

async function sh(command: string[], cwd = SUITE): Promise<string> {
  const child = Bun.spawn(command, { cwd, stdout: 'pipe', stderr: 'pipe' })
  const [stdout, stderr, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited])
  if (code !== 0) throw new Error(`${command.join(' ')}\n${stdout}${stderr}`)
  return stdout
}

const transpiler = new Bun.Transpiler({ loader: 'ts' })

/** Bun's own library means no packages and no `node:` modules, also not by way of a file in `ts/`. */
async function assertOnlyBun(path: string, seen = new Set<string>()): Promise<void> {
  if (seen.has(path)) return
  seen.add(path)
  for (const { path: imported } of transpiler.scanImports(await Bun.file(path).text())) {
    if (imported === 'bun' || imported.startsWith('bun:')) continue
    if (!imported.startsWith('.')) throw new Error(`${path} imports ${imported}`)
    await assertOnlyBun(Bun.resolveSync(imported, path.slice(0, path.lastIndexOf('/'))), seen)
  }
}

/** What suite/CONTRACT.md rules out in Haskell. */
const TUNING = 'unsafe|MagicHash|UnboxedTuples|foreign import|INLINE|SPECIALI[SZ]E|RULES|OPTIONS_GHC|Strict #'

async function buildHaskell(project: Project): Promise<string> {
  const { id } = project
  const found = await sh(['sh', '-c', `grep -rnE '${TUNING}' ${id}/haskell || true`])
  if (found !== '') throw new Error(`not allowed: ${found}`)
  const threads = project.kind === 'parallel' ? ['-threaded', '-with-rtsopts=-N'] : []
  const out = `/tmp/haskell/${id}`
  mkdirSync(out, { recursive: true })
  await sh(['ghc', '@/repo/haskell.flags', ...threads, `-ilib/haskell:${id}/haskell`, '-outputdir', out, '-o', `${out}/main`, `${id}/haskell/Main.hs`])
  return sh(['cp', `${out}/main`, `/repo/out/${id}/haskell`])
}

async function build(project: Project): Promise<void> {
  const { id } = project
  const out = `/repo/out/${id}`
  mkdirSync(out, { recursive: true })
  if (only === 'haskell') return void (await buildHaskell(project))
  const entriesIn = (source: string) => [`${id}/${source}/main.ts`, `${id}/${source}/worker.ts`].filter((path) => existsSync(`${SUITE}/${path}`))
  const bundle = (source: string, target: string, dir: string) =>
    sh(['bun', 'build', ...entriesIn(source), `--target=${target}`, '--minify', `--root=${id}/${source}`, `--outdir=${out}/${dir}`])
  const std = project.std === undefined ? 'ts' : 'bun'
  if (std === 'bun') for (const entry of entriesIn('bun')) await assertOnlyBun(`${SUITE}/${entry}`)
  const steps = [
    sh(['bun', 'check', ...new Set([...entriesIn('ts'), ...entriesIn(std)])]),
    bundle('ts', 'node', 'node'),
    bundle('ts', 'bun', 'bun'),
    bundle(std, 'bun', 'bun-std'),
    sh(['bun', 'compile', ...entriesIn('ts'), `--outfile=${out}/bun-aot`]),
    sh(['bun', 'compile', ...entriesIn(std), `--outfile=${out}/bun-std-aot`]),
  ]
  if (project.kind !== 'js-only') {
    steps.push(
      (async () => {
        const unformatted = await sh(['gofmt', '-l', `${id}/go`])
        if (unformatted !== '') throw new Error(`gofmt: ${unformatted}`)
        await sh(['go', 'vet', `./${id}/go`])
        // Go once left a truncated executable when it wrote straight to the macOS bind mount.
        await sh(['go', 'build', '-o', `/tmp/${id}`, `./${id}/go`])
        return sh(['cp', `/tmp/${id}`, `${out}/go`])
      })(),
      (async () => {
        await sh(['cargo', 'fmt', '--check', '-p', id])
        await sh(['cargo', 'clippy', '--release', '-q', '-p', id, '--', '-D', 'warnings'])
        await sh(['cargo', 'build', '--release', '-q', '-p', id])
        return sh(['cp', `${process.env.CARGO_TARGET_DIR}/release/${id}`, `${out}/rust`])
      })(),
      buildHaskell(project),
    )
  }
  await Promise.all(steps)
}

type Result = { variant: Variant; answer: string; ms: number; note: string }

async function runOne(project: Project, variant: Variant): Promise<Result> {
  const start = performance.now()
  const stdout = await sh(commandOf(project, variant), '/repo')
  const wall = performance.now() - start
  if (project.kind === 'cli') return { variant, answer: stdout, ms: wall, note: `wall ${wall.toFixed(0)} ms, ${stdout.length} bytes` }
  const { checksum, iterationsMs } = JSON.parse(stdout) as { checksum: string; iterationsMs: number[] }
  const late = iterationsMs.slice(iterationsMs.length >> 1).sort((a, b) => a - b)
  const ms = late[late.length >> 1]!
  const note = `first ${iterationsMs[0]!.toFixed(1)} ms, later ${ms.toFixed(1)} ms, wall ${(wall / 1000).toFixed(1)} s`
  return { variant, answer: checksum, ms, note }
}

/** All agree, except that the two std variants may have an answer of their own where the project says so. */
function agree(project: Project, results: Result[]): boolean {
  const answers = (some: Result[]) => new Set(some.map((r) => r.answer)).size
  if (project.std?.answer !== 'own') return answers(results) === 1
  // With --only there are no std results.
  return answers(results.filter((r) => !isStd(r.variant))) === 1 && answers(results.filter((r) => isStd(r.variant))) <= 1
}

/**
 * Leaves the outcome for bench/report.ts. The times come from one run on a machine that may be busy. A cli has none:
 * most of its time here goes to loading the executable through the macOS bind mount.
 */
function save(project: Project, ok: boolean, results: Result[]): Promise<number> {
  const ms = project.kind === 'cli' ? {} : Object.fromEntries(results.map((r) => [r.variant, r.ms]))
  return Bun.write(`/repo/out/checks/${project.id}.json`, `${JSON.stringify({ ok, at: new Date().toISOString(), ms })}\n`)
}

let failed = false
for (const project of projects) {
  try {
    if (project.prepare !== undefined) await sh(['bun', project.prepare], '/repo')
    await build(project)
    if (flags.includes('--no-run')) continue
    const results: Result[] = []
    for (const variant of only === undefined ? variantsOf(project) : (['rust', only] as const)) results.push(await runOne(project, variant))
    const same = agree(project, results)
    failed ||= !same
    if (only === undefined) await save(project, same, results)
    console.log(`${same ? 'ok  ' : 'FAIL'} ${project.id}`)
    for (const r of results) {
      const answer = project.kind === 'cli' ? Bun.hash.crc32(r.answer).toString(16) : r.answer
      console.log(`     ${r.variant.padEnd(11)} ${answer}  ${r.note}`)
    }
  } catch (error) {
    failed = true
    if (only === undefined) await save(project, false, [])
    console.log(`FAIL ${project.id}\n${error instanceof Error ? error.message : error}`)
  }
}
process.exit(failed ? 1 : 0)
