import { config } from '../ts/src/config.ts'
import { ApiError } from './http.ts'

const sign = (userId: string) => new Bun.CryptoHasher('sha256', config.authSecret).update(userId)

export const unauthorized = () => new ApiError(401, 'unauthorized')
export const createToken = (userId: number) => `${userId}.${sign(String(userId)).digest('hex')}`

/** The id of the user whose token the request carries. */
export function requireUser(req: Request): number {
  const header = req.headers.get('authorization') ?? ''
  const [, userId, signature] = /^Bearer (0|[1-9][0-9]{0,8})\.([0-9a-f]{64})$/.exec(header) ?? []
  if (userId === undefined || signature === undefined) throw unauthorized()
  if (!crypto.timingSafeEqual(sign(userId).digest(), Uint8Array.fromHex(signature))) throw unauthorized()
  return Number(userId)
}
