import { config } from '../ts/src/config.ts'
import { ApiError, failure } from './http.ts'
import { analytics, exportTrades, getMarket, listMarkets, resolveMarket, runSimulation } from './markets.ts'
import { cancelOrder, createUser, placeOrder, portfolio } from './trading.ts'

Bun.serve({
  port: config.port,
  hostname: '0.0.0.0',
  reusePort: true,
  routes: {
    '/healthz': { GET: Response.json({ ok: true }) },
    '/users': { POST: createUser },
    '/markets': { GET: listMarkets },
    '/markets/:id': { GET: getMarket },
    '/markets/:id/orders': { POST: placeOrder },
    '/markets/:id/analytics': { GET: analytics },
    '/markets/:id/simulate': { POST: runSimulation },
    '/markets/:id/resolve': { POST: resolveMarket },
    '/markets/:id/trades.csv': { GET: exportTrades },
    '/orders/:id': { DELETE: cancelOrder },
    '/me/portfolio': { GET: portfolio },
  },
  fetch: () => failure(404, 'not_found'),
  error(error) {
    if (error instanceof ApiError) return failure(error.status, error.message)
    console.error(error)
    return failure(500, 'internal')
  },
})
