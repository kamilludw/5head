import projects from './projects.json'

export type Variant = 'node' | 'bun' | 'bun-aot' | 'go' | 'rust'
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
}

export const PROJECTS = projects as Project[]

export function variantsOf(project: Project): Variant[] {
  return project.kind === 'js-only' ? ['node', 'bun', 'bun-aot'] : ['node', 'bun', 'bun-aot', 'go', 'rust']
}

export function commandOf(project: Project, variant: Variant): string[] {
  const out = `/repo/out/${project.id}`
  const args = project.args ?? [String(project.iterations ?? 1)]
  if (variant === 'node') return ['node', `${out}/node/main.js`, ...args]
  if (variant === 'bun') return ['bun', `${out}/bun/main.js`, ...args]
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
