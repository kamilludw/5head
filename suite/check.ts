// Type checks, lints, builds and runs projects in every variant, and compares what they print.
// Usage, inside the 5head image: bun suite/check.ts [--no-run | --no-build] [--only=java,java-aot] [id ...]
// With --only it builds those variants alone and compares them with the Rust program built earlier.
import { existsSync, mkdirSync } from 'node:fs'
import { OTHERS, type Other, type Project, type Variant, commandOf, findProjects, isStd, variantsOf } from './variants.ts'

const SUITE = '/repo/suite'
const flags = process.argv.slice(2).filter((arg) => arg.startsWith('--'))
const only = flags.find((flag) => flag.startsWith('--only='))?.slice(7).split(',').map((name) => {
  const variant = OTHERS.find((other) => other === name)
  if (variant === undefined) throw new Error(`--only takes ${OTHERS.join(', ')}`)
  return variant
})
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

/** What suite/CONTRACT.md rules out. */
const TUNING: Partial<Record<Language, string>> = {
  haskell: 'unsafe|MagicHash|UnboxedTuples|foreign import|INLINE|SPECIALI[SZ]E|RULES|OPTIONS_GHC|Strict #',
  ocaml: 'unsafe|Obj\\.|external |\\[@+(inline|unrolled|specialise|local|unboxed|tail_mod_cons)|Gc\\.',
  csharp: 'unsafe|System\\.Runtime\\.(Intrinsics|CompilerServices\\.Unsafe)|System\\.Numerics\\.(Vector|Tensors)|MethodImpl|SkipLocalsInit|MemoryMarshal|stackalloc|ArrayPool|GCSettings|#pragma',
  java: 'Unsafe|jdk\\.incubator|SuppressWarnings|java\\.lang\\.foreign',
}
type Language = 'haskell' | 'ocaml' | 'csharp' | 'java' | 'arnie'

async function assertUntuned(id: string, language: Language): Promise<void> {
  const pattern = TUNING[language]
  if (pattern === undefined) return
  const found = await sh(['sh', '-c', `grep -rnE '${pattern}' ${id}/${language} || true`])
  if (found !== '') throw new Error(`not allowed: ${found}`)
}

const filesIn = async (command: string) => (await sh(['sh', '-c', command])).trim().split('\n')

/** Programs are linked in the container's own file system: Go once left a truncated executable on the macOS bind mount. */
const BUILD: Record<Other, (project: Project, tmp: string, out: string) => Promise<unknown>> = {
  async go({ id }, tmp, out) {
    const unformatted = await sh(['gofmt', '-l', `${id}/go`])
    if (unformatted !== '') throw new Error(`gofmt: ${unformatted}`)
    await sh(['go', 'vet', `./${id}/go`])
    await sh(['go', 'build', '-o', `${tmp}/main`, `./${id}/go`])
    await sh(['cp', `${tmp}/main`, `${out}/go`])
  },
  async rust({ id }, _tmp, out) {
    await sh(['cargo', 'fmt', '--check', '-p', id])
    await sh(['cargo', 'clippy', '--release', '-q', '-p', id, '--', '-D', 'warnings'])
    await sh(['cargo', 'build', '--release', '-q', '-p', id])
    await sh(['cp', `${process.env.CARGO_TARGET_DIR}/release/${id}`, `${out}/rust`])
  },
  async haskell({ id, kind }, tmp, out) {
    await assertUntuned(id, 'haskell')
    const threads = kind === 'parallel' ? ['-threaded', '-with-rtsopts=-N'] : []
    await sh(['ghc', '@/repo/haskell.flags', ...threads, `-ilib/haskell:${id}/haskell`, '-outputdir', tmp, '-o', `${tmp}/main`, `${id}/haskell/Main.hs`])
    await sh(['cp', `${tmp}/main`, `${out}/haskell`])
  },
  async ocaml({ id }, tmp, out) {
    await assertUntuned(id, 'ocaml')
    await sh(['sh', '-c', `cp lib/ocaml/*.ml ${id}/ocaml/*.ml ${tmp}`])
    const sources = (await sh(['sh', '-c', 'ocamlfind ocamldep -sort *.ml'], tmp)).trim().split(' ')
    await sh(['ocamlfind', 'ocamlopt', '-w', '+a-4-9-40-41-42-44-45-70', '-warn-error', '+a', '-package', 'mtime.clock.os,yojson,re,eio_main,domainslib', '-linkpkg', ...sources, '-o', 'main'], tmp)
    await sh(['cp', `${tmp}/main`, `${out}/ocaml`])
  },
  async csharp({ id }, tmp, out) {
    await assertUntuned(id, 'csharp')
    await sh(['dotnet', 'build', 'lib/csharp/Suite.csproj', '-c', 'Release', `-p:Id=${id}`, '-o', tmp, '--nologo', '-v', 'quiet'])
    await sh(['sh', '-c', `mkdir -p ${out}/csharp && cp ${tmp}/main.dll ${tmp}/main.runtimeconfig.json ${tmp}/main.deps.json ${out}/csharp`])
  },
  async 'csharp-aot'({ id }, tmp, out) {
    await sh(['dotnet', 'publish', 'lib/csharp/Suite.csproj', '-c', 'Release', `-p:Id=${id}`, '-p:PublishAot=true', '-o', tmp, '--nologo', '-v', 'quiet'])
    await sh(['cp', `${tmp}/main`, `${out}/csharp-aot`])
  },
  async java({ id }, tmp, out) {
    await assertUntuned(id, 'java')
    const sources = await filesIn(`find lib/java ${id}/java -name '*.java'`)
    await sh(['javac', '-Xlint:all', '-Werror', '-cp', '/opt/java-libs/*', '-d', tmp, ...sources])
    await sh(['sh', '-c', `mkdir -p ${out}/java && jar --create --file /tmp/${id}.jar -C ${tmp} . && cp /tmp/${id}.jar ${out}/java/main.jar`])
  },
  async 'java-aot'({ id }, tmp, out) {
    const sources = await filesIn(`find lib/java ${id}/java -name '*.java'`)
    await sh(['/opt/graalvm/bin/javac', '-cp', '/opt/java-libs/*', '-d', tmp, ...sources])
    const settings = existsSync(`${SUITE}/${id}/java/META-INF`) ? `:${SUITE}/${id}/java` : ''
    await sh(['/opt/graalvm/bin/native-image', '-cp', `${tmp}${settings}:/opt/java-libs/*`, '-o', `${tmp}/main`, 'Main'])
    await sh(['cp', `${tmp}/main`, `${out}/java-aot`])
  },
  async arnie({ id }, tmp, out) {
    await sh(['sh', '-c', `cp -r lib/arnie/. ${id}/arnie/. ${tmp}`])
    for (const file of await filesIn(`find ${tmp} -name '*.arn'`)) await sh(['arnie', 'fmt', file, '--check'], tmp)
    await sh(['arnie', 'build', 'main.arn', '-o', `${tmp}/main`, '--release'], tmp)
    await sh(['cp', `${tmp}/main`, `${out}/arnie`])
  },
}

async function buildOther(project: Project, variant: Other): Promise<void> {
  const tmp = `/tmp/build/${project.id}/${variant}`
  mkdirSync(tmp, { recursive: true })
  await BUILD[variant](project, tmp, `/repo/out/${project.id}`)
}

const othersOf = (project: Project) => OTHERS.filter((variant) => variantsOf(project).includes(variant) && (only === undefined || only.includes(variant)))

async function build(project: Project): Promise<void> {
  const { id } = project
  const out = `/repo/out/${id}`
  mkdirSync(out, { recursive: true })
  const others = othersOf(project).map((variant) => buildOther(project, variant))
  if (only !== undefined) return void (await Promise.all(others))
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
  await Promise.all([...steps, ...others])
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
    if (!flags.includes('--no-build')) await build(project)
    if (flags.includes('--no-run')) continue
    const results: Result[] = []
    for (const variant of only === undefined ? variantsOf(project) : (['rust', ...othersOf(project)] as const)) results.push(await runOne(project, variant))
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
