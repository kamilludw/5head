import { respond } from '../../http/bun.ts'
import { port } from '../../http/types.ts'
import { handler } from './tiny.ts'

Bun.serve({ port, hostname: '0.0.0.0', fetch: (req) => respond(handler, req) })
