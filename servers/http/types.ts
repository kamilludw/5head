export type Request = { method: string; path: string; body(): Promise<string> }
export type Reply = { status: number; json: unknown }
export type Handler = (request: Request) => Promise<Reply>

export const port = Number(process.env.PORT ?? 8080)
export const notFound: Reply = { status: 404, json: { error: 'not_found' } }
export const badRequest: Reply = { status: 400, json: { error: 'bad_request' } }
export const ok: Reply = { status: 200, json: { ok: true } }

/** The JSON object in `text`, or null. */
export function parseObject(text: string): Record<string, unknown> | null {
  try {
    const value: unknown = JSON.parse(text)
    return typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : null
  } catch {
    return null
  }
}
