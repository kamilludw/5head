import { common, healthz } from '../../http/bun-std.ts'
import { handler } from '../ts/bid.ts'

Bun.serve({
  ...common,
  routes: {
    '/healthz': healthz,
    '/bid': {
      async POST(req) {
        const { status, json } = await handler({ method: 'POST', path: '/bid', body: () => req.text() })
        return Response.json(json, { status })
      },
    },
  },
})
