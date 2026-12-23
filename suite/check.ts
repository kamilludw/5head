// Type checks, lints, builds and runs projects in every variant, and compares what they print.
// Usage, inside the 5head image: bun suite/check.ts [--no-run] [id ...]
import { existsSync, mkdirSync } from 'node:fs'
import { type Project, type Variant, commandOf, findProjects, variantsOf } from './variants.ts'

const SUITE = '/repo/suite'
const flags = process.argv.slice(2).filter((arg) => arg.startsWith('--'))
const projects = findProjects(process.argv.slice(2).filter((arg) => !arg.startsWith('--')))

async function sh(command: string[], cwd = SUITE): Promise<string> {
  const child = Bun.spawn(command, { cwd, stdout: 'pipe', stderr: 'pipe' })
  const [stdout, stderr, code] = await Promise.all([child.stdout.text(), child.stderr.text(), child.exited])
  if (code !== 0) throw new Error(`${command.join(' ')}\n${stdout}${stderr}`)
  return stdout
}

async function build(project: Project): Promise<void> {
  const { id } = project
  const out = `/repo/out/${id}`
  mkdirSync(out, { recursive: true })
  const entries = [`${id}/ts/main.ts`, `${id}/ts/worker.ts`].filter((path) => existsSync(`${SUITE}/${path}`))
  const bundle = (target: string, dir: string) =>
    sh(['bun', 'build', ...entries, `--target=${target}`, '--minify', `--root=${id}/ts`, `--outdir=${out}/${dir}`])
  const steps = [
    sh(['bun', 'check', ...entries]),
    bundle('node', 'node'),
    bundle('bun', 'bun'),
    sh(['bun', 'compile', ...entries, `--outfile=${out}/bun-aot`]),
  ]
  if (project.kind !== 'js-only') {
    steps.push(
      (async () => {
        const unformatted = await sh(['gofmt', '-l', `${id}/go`])
        if (unformatted !== '') throw new Error(`gofmt: ${unformatted}`)
        await sh(['go', 'vet', `./${id}/go`])
        return sh(['go', 'build', '-o', `${out}/go`, `./${id}/go`])
      })(),
      (async () => {
        await sh(['cargo', 'fmt', '--check', '-p', id])
        await sh(['cargo', 'clippy', '--release', '-q', '-p', id, '--', '-D', 'warnings'])
        await sh(['cargo', 'build', '--release', '-q', '-p', id])
        return sh(['cp', `${process.env.CARGO_TARGET_DIR}/release/${id}`, `${out}/rust`])
      })(),
    )
  }
  await Promise.all(steps)
}

type Result = { variant: Variant; answer: string; note: string }

async function runOne(project: Project, variant: Variant): Promise<Result> {
  const start = performance.now()
  const stdout = await sh(commandOf(project, variant), '/repo')
  const wall = performance.now() - start
  if (project.kind === 'cli') return { variant, answer: stdout, note: `wall ${wall.toFixed(0)} ms, ${stdout.length} bytes` }
  const { checksum, iterationsMs } = JSON.parse(stdout) as { checksum: string; iterationsMs: number[] }
  const late = iterationsMs.slice(iterationsMs.length >> 1).sort((a, b) => a - b)
  const note = `first ${iterationsMs[0]!.toFixed(1)} ms, later ${late[late.length >> 1]!.toFixed(1)} ms, wall ${(wall / 1000).toFixed(1)} s`
  return { variant, answer: checksum, note }
}

let failed = false
for (const project of projects) {
  try {
    if (project.prepare !== undefined) await sh(['bun', project.prepare], '/repo')
    await build(project)
    if (flags.includes('--no-run')) continue
    const results: Result[] = []
    for (const variant of variantsOf(project)) results.push(await runOne(project, variant))
    const same = results.every((r) => r.answer === results[0]!.answer)
    failed ||= !same
    console.log(`${same ? 'ok  ' : 'FAIL'} ${project.id}`)
    for (const r of results) {
      const answer = project.kind === 'cli' ? Bun.hash.crc32(r.answer).toString(16) : r.answer
      console.log(`     ${r.variant.padEnd(8)} ${answer}  ${r.note}`)
    }
  } catch (error) {
    failed = true
    console.log(`FAIL ${project.id}\n${error instanceof Error ? error.message : error}`)
  }
}
process.exit(failed ? 1 : 0)
