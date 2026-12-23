import { badRequest, common, healthz } from '../../http/bun-std.ts'

const streams = new Set<ReadableStreamDirectController>()

function openStream(): Response {
  let controller: ReadableStreamDirectController
  const body = new ReadableStream({
    type: 'direct',
    // It returns no promise and does not close the stream, so that stays open.
    pull(c) {
      controller = c
      streams.add(c)
    },
    cancel() {
      streams.delete(controller)
    },
  })
  return new Response(body, { headers: { 'content-type': 'text/event-stream', 'cache-control': 'no-cache' } })
}

Bun.serve({
  ...common,
  // The default closes a stream after 10 quiet seconds; the other runtimes have no such limit.
  idleTimeout: 0,
  routes: {
    '/healthz': healthz,
    '/events': openStream,
    '/ws': (req, server) => (server.upgrade(req) ? undefined : badRequest()),
    '/broadcast': {
      async POST(req, server) {
        const text = await req.text()
        server.publish('all', text)
        for (const stream of streams) {
          void stream.write(`data: ${text}\n\n`)
          void stream.flush()
        }
        return Response.json({ ok: true })
      },
    },
  },
  websocket: {
    open: (socket) => void socket.subscribe('all'),
    message: (socket, message) => void socket.send(message),
  },
})
