import { type IncomingMessage, type ServerResponse, createServer } from 'node:http'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import pg from 'pg'
import { type Db, type Input, type Output, type Queryable, type Route, createRoutes, errorOutput, notFound } from './app.ts'
import { config } from './config.ts'

// node-postgres only keeps a prepared statement on the connection if the query has a name.
const statementNames = new Map<string, string>()
function named(text: string, values: unknown[]) {
  let name = statementNames.get(text)
  if (name === undefined) {
    name = `s${statementNames.size}`
    statementNames.set(text, name)
  }
  return { name, text, values }
}

const pool = new pg.Pool({ connectionString: config.databaseUrl, max: config.poolSize })
pool.on('error', (error) => console.error(error))

const db: Db = {
  async query(sql, params) {
    return (await pool.query(named(sql, params))).rows
  },
  async tx(fn) {
    const client = await pool.connect()
    let broken = false
    const tx: Queryable = {
      async query(sql, params) {
        return (await client.query(named(sql, params))).rows
      },
    }
    try {
      await client.query('BEGIN')
      const result = await fn(tx)
      await client.query('COMMIT')
      return result
    } catch (error) {
      await client.query('ROLLBACK').catch(() => {
        broken = true
      })
      throw error
    } finally {
      client.release(broken)
    }
  },
}

const routes = createRoutes(db, config.authSecret).map((route) => ({ route, segments: route.path.split('/') }))

function findRoute(method: string | undefined, path: string): { route: Route; params: Input['params'] } {
  const parts = path.split('/')
  for (const { route, segments } of routes) {
    if (route.method !== method || segments.length !== parts.length) continue
    const params: Input['params'] = {}
    const matches = segments.every((segment, i) => {
      if (!segment.startsWith(':')) return segment === parts[i]
      params[segment.slice(1)] = parts[i]
      return true
    })
    if (matches) return { route, params }
  }
  throw notFound()
}

async function readBody(req: IncomingMessage): Promise<string> {
  const chunks: Buffer[] = []
  for await (const chunk of req) chunks.push(chunk)
  return Buffer.concat(chunks).toString('utf8')
}

async function respond(req: IncomingMessage): Promise<Output> {
  try {
    const [path = '', search = ''] = (req.url ?? '').split('?', 2)
    const { route, params } = findRoute(req.method, path)
    return await route.handle({
      params,
      query: new URLSearchParams(search),
      authorization: req.headers.authorization ?? null,
      body: () => readBody(req),
    })
  } catch (error) {
    return errorOutput(error)
  }
}

async function send(res: ServerResponse, output: Output): Promise<void> {
  if ('csv' in output) {
    res.writeHead(output.status, { 'content-type': 'text/csv' })
    await pipeline(Readable.from(output.csv), res)
    return
  }
  const body = JSON.stringify(output.json)
  res.writeHead(output.status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) })
  res.end(body)
}

const server = createServer((req, res) => {
  respond(req)
    .then((output) => send(res, output))
    .catch((error) => {
      console.error(error)
      res.destroy()
    })
})
server.listen({ port: config.port, host: '0.0.0.0', reusePort: true })
