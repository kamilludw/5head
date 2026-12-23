import { type BunRequest, SQL } from 'bun'
import { type Db, type Output, type Route, createRoutes, errorOutput, notFound } from './app.ts'
import { config } from './config.ts'

const sql = new SQL(config.databaseUrl, { max: config.poolSize })

const db: Db = {
  query: (text, params) => sql.unsafe(text, params),
  tx: (fn) => sql.begin((tx) => fn({ query: (text, params) => tx.unsafe(text, params) })) as ReturnType<typeof fn>,
}

const encoder = new TextEncoder()
function toResponse(output: Output): Response {
  if (!('csv' in output)) return Response.json(output.json, { status: output.status })
  const chunks = output.csv[Symbol.asyncIterator]()
  const body = new ReadableStream<Uint8Array>({
    async pull(controller) {
      const { done, value } = await chunks.next()
      if (done) controller.close()
      else controller.enqueue(encoder.encode(value))
    },
  })
  return new Response(body, { status: output.status, headers: { 'content-type': 'text/csv' } })
}

function toHandler(route: Route) {
  return async (req: BunRequest): Promise<Response> => {
    try {
      const start = req.url.indexOf('?')
      const output = await route.handle({
        params: req.params,
        query: new URLSearchParams(start === -1 ? '' : req.url.slice(start + 1)),
        authorization: req.headers.get('authorization'),
        body: () => req.text(),
      })
      return toResponse(output)
    } catch (error) {
      return toResponse(errorOutput(error))
    }
  }
}

const routes: Record<string, Partial<Record<Route['method'], ReturnType<typeof toHandler>>>> = {}
for (const route of createRoutes(db, config.authSecret)) {
  routes[route.path] = { ...routes[route.path], [route.method]: toHandler(route) }
}

Bun.serve({
  port: config.port,
  hostname: '0.0.0.0',
  reusePort: true,
  routes,
  fetch: () => toResponse(errorOutput(notFound())),
})
