import type { Outcome } from '../ts/src/domain.ts'

/** Thrown anywhere in a handler; the `error` hook of Bun.serve turns it into the response. */
export class ApiError extends Error {
  readonly status: number
  constructor(status: number, code: string) {
    super(code)
    this.status = status
  }
}

export const failure = (status: number, error: string) => Response.json({ error }, { status })
export const notFound = () => new ApiError(404, 'not_found')
export const badRequest = () => new ApiError(400, 'bad_request')

export async function jsonObject(req: Request): Promise<Record<string, unknown>> {
  const value: unknown = await req.json().catch(() => null)
  if (typeof value !== 'object' || value === null || Array.isArray(value)) throw badRequest()
  return value as Record<string, unknown>
}

export function asInt(value: unknown, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) throw badRequest()
  return value
}

export function asOutcome(value: unknown): Outcome {
  if (value !== 'yes' && value !== 'no') throw badRequest()
  return value
}

export function pathId(id: string): number {
  if (!/^[1-9][0-9]{0,8}$/.test(id)) throw notFound()
  return Number(id)
}

export function queryInt(raw: string | null, fallback: number, min: number, max: number): number {
  if (raw === null) return fallback
  if (!/^[0-9]{1,9}$/.test(raw)) throw badRequest()
  return asInt(Number(raw), min, max)
}
