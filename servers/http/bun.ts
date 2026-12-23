import type { Handler } from './types.ts'

export async function respond(handler: Handler, req: Request): Promise<Response> {
  try {
    const path = req.url.slice(req.url.indexOf('/', 8))
    const reply = await handler({ method: req.method, path, body: () => req.text() })
    return Response.json(reply.json, { status: reply.status })
  } catch (error) {
    console.error(error)
    return Response.json({ error: 'internal' }, { status: 500 })
  }
}
