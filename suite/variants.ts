import projects from './projects.json'

/** `bun-std` and `bun-std-aot` are Bun again, with its own library in place of packages and hand-written code. */
type ScriptVariant = 'node' | 'bun' | 'bun-aot' | 'bun-std' | 'bun-std-aot'
/** `-aot` is the same source compiled ahead of time. */
export const OTHERS = ['go', 'rust', 'haskell', 'ocaml', 'csharp', 'csharp-aot', 'java', 'java-aot', 'arnie'] as const
export type Other = (typeof OTHERS)[number]
export type Variant = ScriptVariant | Other
export const VARIANTS: Variant[] = ['node', 'bun', 'bun-aot', 'bun-std', 'bun-std-aot', ...OTHERS]

export type Project = {
  id: string
  title: string
  kind: 'batch' | 'js-only' | 'parallel' | 'cli'
  /** Rounds passed to `run`; a cli has none. */
  iterations?: number
  /** Arguments of a cli, relative to the repository. */
  args?: string[]
  /** Script that writes a cli's input. */
  prepare?: string
  /** What `bun/` does differently from `ts/`. Without it Bun has nothing to offer here, and the std variants run `ts/`. */
  std?: {
    uses: string
    /** `own` if the result is as valid as the others' but not the same. */
    answer: 'same' | 'own'
    /** Most of the timed work happens in Bun's native code. */
    native: boolean
  }
  /** Languages that can't express the program, and why. */
  without?: Partial<Record<Other, string>>
}

export const PROJECTS = projects as Project[]

/** Arnie has no WebSockets and no Postgres client, and its HTTP server closes every connection. */
export const SERVICE_VARIANTS = VARIANTS.filter((variant) => variant !== 'arnie')

/** The rest runs TypeScript. */
export const isOther = (variant: Variant): variant is Other => (OTHERS as readonly Variant[]).includes(variant)

export function variantsOf(project: Project): Variant[] {
  return VARIANTS.filter((variant) => !isOther(variant) || (project.kind !== 'js-only' && project.without?.[variant] === undefined))
}

export const isStd = (variant: Variant) => variant === 'bun-std' || variant === 'bun-std-aot'

const runJar = (path: string) => ['java', '-cp', `${path}:/opt/java-libs/*`, 'Main']

/** How to start a service that was built into `directory`. */
export function serverCommand(directory: string, variant: Variant): string[] {
  if (variant === 'node') return ['node', `${directory}/node.mjs`]
  if (variant === 'bun' || variant === 'bun-std') return ['bun', `${directory}/${variant}.js`]
  if (variant === 'csharp') return ['dotnet', `${directory}/csharp/main.dll`]
  if (variant === 'java') return runJar(`${directory}/java/main.jar`)
  return [`${directory}/${variant}`]
}

export function commandOf(project: Project, variant: Variant): string[] {
  const out = `/repo/out/${project.id}`
  const args = project.args ?? [String(project.iterations ?? 1)]
  if (variant === 'node') return ['node', `${out}/node/main.js`, ...args]
  if (variant === 'bun') return ['bun', `${out}/bun/main.js`, ...args]
  if (variant === 'bun-std') return ['bun', `${out}/bun-std/main.js`, ...args]
  if (variant === 'csharp') return ['dotnet', `${out}/csharp/main.dll`, ...args]
  if (variant === 'java') return [...runJar(`${out}/java/main.jar`), ...args]
  return [`${out}/${variant}`, ...args]
}

export function findProjects(ids: string[]): Project[] {
  if (ids.length === 0) return PROJECTS
  return ids.map((id) => {
    const project = PROJECTS.find((p) => p.id === id)
    if (project === undefined) throw new Error(`no project ${id} in suite/projects.json`)
    return project
  })
}
