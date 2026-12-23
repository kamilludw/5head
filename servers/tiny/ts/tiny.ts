import { type Handler, badRequest, notFound, ok, parseObject } from '../../http/types.ts'

type Entry = { value: string; version: number }
const entries = new Map<string, Entry>()

export const handler: Handler = async ({ method, path, body }) => {
  if (path === '/healthz') return ok
  if (!path.startsWith('/kv/')) return notFound
  const key = path.slice(4)

  if (method === 'GET') {
    const entry = entries.get(key)
    return entry === undefined ? notFound : { status: 200, json: { key, value: entry.value, version: entry.version } }
  }
  if (method !== 'PUT') return notFound
  const value = parseObject(await body())?.value
  if (typeof value !== 'string') return badRequest
  const version = (entries.get(key)?.version ?? 0) + 1
  entries.set(key, { value, version })
  return { status: 200, json: { key, version } }
}
