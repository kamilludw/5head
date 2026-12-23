import { cpus, release, totalmem, type } from 'node:os'

export const ROOT = new URL('..', import.meta.url).pathname
const cpu = cpus()[0]!.model
/** Results of different machines live side by side. Set MACHINE to tell two of the same model apart. */
export const MACHINE = process.env.MACHINE ?? cpu.toLowerCase().replace(/[^a-z0-9]+/g, '-')
export const RESULTS = `${ROOT}/results/${MACHINE}`

export const describeMachine = (docker: { version: string; cpus: number; memory: number }, commit: string) => ({
  cpu,
  cores: cpus().length,
  memoryGb: Math.round(totalmem() / 2 ** 30),
  os: `${type()} ${release()}`,
  docker: docker.version,
  vmCpus: docker.cpus,
  vmMemoryGb: Number((docker.memory / 2 ** 30).toFixed(1)),
  commit,
  measuredAt: new Date().toISOString(),
})
