import { respond } from '../../http/bun.ts'
import { type Handler, notFound, ok, port } from '../../http/types.ts'

const encoder = new TextEncoder()
const streams = new Set<ReadableStreamDefaultController<Uint8Array>>()

const handler: Handler = async ({ method, path, body }) => {
  if (path === '/healthz') return ok
  if (path !== '/broadcast' || method !== 'POST') return notFound
  const text = await body()
  server.publish('all', text)
  const event = encoder.encode(`data: ${text}\n\n`)
  for (const stream of streams) stream.enqueue(event)
  return ok
}

function openStream(): Response {
  let controller: ReadableStreamDefaultController<Uint8Array>
  const body = new ReadableStream<Uint8Array>({
    start(c) {
      controller = c
      streams.add(c)
    },
    cancel() {
      streams.delete(controller)
    },
  })
  return new Response(body, { headers: { 'content-type': 'text/event-stream', 'cache-control': 'no-cache' } })
}

const server = Bun.serve({
  port,
  hostname: '0.0.0.0',
  // The default closes a stream after 10 quiet seconds; the other runtimes have no such limit.
  idleTimeout: 0,
  fetch(req, server) {
    const path = new URL(req.url).pathname
    if (path === '/events') return openStream()
    if (path === '/ws') return server.upgrade(req) ? undefined : Response.json({ error: 'bad_request' }, { status: 400 })
    return respond(handler, req)
  },
  websocket: {
    open: (socket) => void socket.subscribe('all'),
    message: (socket, message) => void socket.send(message),
  },
})
