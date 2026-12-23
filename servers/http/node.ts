import { type IncomingMessage, type Server, type ServerResponse, createServer } from 'node:http'
import { type Handler, port } from './types.ts'

export async function readBody(req: IncomingMessage): Promise<string> {
  const chunks: Buffer[] = []
  for await (const chunk of req) chunks.push(chunk)
  return Buffer.concat(chunks).toString('utf8')
}

/** `intercept` may take over a request by returning true. */
export function serve(handler: Handler, intercept?: (req: IncomingMessage, res: ServerResponse) => boolean): Server {
  const server = createServer(async (req, res) => {
    if (intercept?.(req, res)) return
    let status = 500
    let body = '{"error":"internal"}'
    try {
      const reply = await handler({ method: req.method ?? '', path: req.url ?? '', body: () => readBody(req) })
      status = reply.status
      body = JSON.stringify(reply.json)
    } catch (error) {
      console.error(error)
    }
    res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) })
    res.end(body)
  })
  return server.listen(port, '0.0.0.0')
}
