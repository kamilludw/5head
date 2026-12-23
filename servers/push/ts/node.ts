import type { ServerResponse } from 'node:http'
import { type RawData, WebSocketServer } from 'ws'
import { serve } from '../../http/node.ts'
import { notFound, ok } from '../../http/types.ts'

const streams = new Set<ServerResponse>()

const server = serve(
  async ({ method, path, body }) => {
    if (path === '/healthz') return ok
    if (path !== '/broadcast' || method !== 'POST') return notFound
    const text = await body()
    for (const socket of sockets.clients) socket.send(text)
    for (const stream of streams) stream.write(`data: ${text}\n\n`)
    return ok
  },
  (req, res) => {
    if (req.url !== '/events') return false
    res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache' })
    res.flushHeaders()
    streams.add(res)
    res.on('close', () => streams.delete(res))
    return true
  },
)

const sockets = new WebSocketServer({ server, path: '/ws' })
sockets.on('connection', (socket) => {
  socket.on('message', (data: RawData, isBinary: boolean) => socket.send(data, { binary: isBinary }))
  socket.on('error', () => socket.terminate())
})
