import { SQL, type TransactionSQL } from 'bun'
import { config } from '../ts/src/config.ts'
import { ApiError, notFound } from './http.ts'

// Rows arrive with camel-case keys. Postgres `bigint` arrives as a string, everything else that is a number as a number.
export const sql = new SQL(config.databaseUrl, { max: config.poolSize, transform: SQL.camel })

export async function lockOpenMarket(tx: TransactionSQL, id: number): Promise<void> {
  const [market] = await tx<{ status: string }[]>`SELECT status FROM markets WHERE id = ${id} FOR NO KEY UPDATE`
  if (market === undefined) throw notFound()
  if (market.status !== 'open') throw new ApiError(409, 'market_closed')
}
