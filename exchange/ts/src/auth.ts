import { createHmac, timingSafeEqual } from 'node:crypto'

export function signToken(secret: string, userId: number): string {
  return `${userId}.${createHmac('sha256', secret).update(String(userId)).digest('hex')}`
}

/** The user id in a valid `Authorization` header, else null. */
export function verifyToken(secret: string, header: string | null): number | null {
  const parts = /^Bearer ((0|[1-9][0-9]{0,8})\.[0-9a-f]{64})$/.exec(header ?? '')
  if (parts === null) return null
  const userId = Number(parts[2])
  const expected = signToken(secret, userId)
  return timingSafeEqual(Buffer.from(expected), Buffer.from(parts[1]!)) ? userId : null
}
