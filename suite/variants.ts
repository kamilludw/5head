import projects from './projects.json'

/** `bun-std` and `bun-std-aot` are Bun again, with its own library in place of packages and hand-written code. */
export type Variant = 'node' | 'bun' | 'bun-aot' | 'bun-std' | 'bun-std-aot' | 'go' | 'rust' | 'haskell'
export const VARIANTS: Variant[] = ['node', 'bun', 'bun-aot', 'bun-std', 'bun-std-aot', 'go', 'rust', 'haskell']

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
}

export const PROJECTS = projects as Project[]

/** The others run TypeScript. */
export const isNative = (variant: Variant) => variant === 'go' || variant === 'rust' || variant === 'haskell'

export function variantsOf(project: Project): Variant[] {
  return project.kind === 'js-only' ? VARIANTS.filter((variant) => !isNative(variant)) : VARIANTS
}

export const isStd = (variant: Variant) => variant === 'bun-std' || variant === 'bun-std-aot'

export function commandOf(project: Project, variant: Variant): string[] {
  const out = `/repo/out/${project.id}`
  const args = project.args ?? [String(project.iterations ?? 1)]
  if (variant === 'node') return ['node', `${out}/node/main.js`, ...args]
  if (variant === 'bun') return ['bun', `${out}/bun/main.js`, ...args]
  if (variant === 'bun-std') return ['bun', `${out}/bun-std/main.js`, ...args]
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
