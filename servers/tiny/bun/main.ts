import { badRequest, common, healthz, notFound } from '../../http/bun-std.ts'

type Entry = { value: string; version: number }
const entries = new Map<string, Entry>()

async function readValue(req: Request): Promise<string | undefined> {
  const body: unknown = await req.json().catch(() => null)
  return typeof body === 'object' && body !== null && 'value' in body && typeof body.value === 'string' ? body.value : undefined
}

Bun.serve({
  ...common,
  routes: {
    '/healthz': healthz,
    '/kv/:key': {
      GET({ params: { key } }) {
        const entry = entries.get(key)
        return entry === undefined ? notFound() : Response.json({ key, value: entry.value, version: entry.version })
      },
      async PUT(req) {
        const { key } = req.params
        const value = await readValue(req)
        if (value === undefined) return badRequest()
        const version = (entries.get(key)?.version ?? 0) + 1
        entries.set(key, { value, version })
        return Response.json({ key, version })
      },
    },
  },
})
