// What the three services have in common when they use the router of Bun.serve.

const port = Number(Bun.env.PORT ?? 8080)
export const notFound = () => Response.json({ error: 'not_found' }, { status: 404 })
export const badRequest = () => Response.json({ error: 'bad_request' }, { status: 400 })

export const common = {
  port,
  hostname: '0.0.0.0',
  fetch: notFound,
  error(error: Error): Response {
    console.error(error)
    return Response.json({ error: 'internal' }, { status: 500 })
  },
}

/** Bun answers a fixed response without calling JavaScript. */
export const healthz = Response.json({ ok: true })
