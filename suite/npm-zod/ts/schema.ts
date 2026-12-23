import { z } from 'zod'

const DAY_MS = 86_400_000

export const COUNTRIES = ['BE', 'DK', 'FI', 'GB', 'NL', 'NO', 'PL', 'SE'] as const
export const VENUES = ['airport', 'cinema', 'gym', 'mall', 'metro', 'pub', 'retail', 'street'] as const
export const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] as const

const Name = z.string().trim().min(3).max(60)

/** `YYYY-MM-DD`, turned into days since 1970. */
const Day = z.iso.date().transform((text) => Date.parse(text) / DAY_MS)

/** Whole cents in euro, or an amount as text with its currency. */
const Money = z.union([
  z
    .int()
    .min(1)
    .transform((cents) => ({ cents, currency: 'EUR' })),
  z
    .strictObject({ amount: z.string().regex(/^[0-9]{1,9}\.[0-9]{2}$/), currency: z.enum(['EUR', 'GBP', 'SEK']) })
    .transform(({ amount, currency }) => ({ cents: Number(amount.replace('.', '')), currency })),
])

const Hours = z.tuple([z.int().min(0).max(23), z.int().min(1).max(24)]).refine(([from, to]) => from < to, 'must end after it starts')

const Flight = z
  .strictObject({ start: Day, end: Day, isFlexible: z.boolean().default(false) })
  .refine(({ start, end }) => start <= end, { path: ['end'], error: 'must not be before the start' })

const Goal = z.discriminatedUnion('kind', [
  z.strictObject({ kind: z.literal('impressions'), target: z.int().min(1000) }),
  z.strictObject({ kind: z.literal('share'), percent: z.number().gt(0).max(100) }),
  z.strictObject({ kind: z.literal('spots'), perHour: z.int().min(1).max(60), minGapSeconds: z.int().min(0).default(60) }),
])

const Creative = z.discriminatedUnion('type', [
  z.strictObject({ type: z.literal('image'), id: z.string(), width: z.int().min(1), height: z.int().min(1), seconds: z.int().min(1).max(60).default(10) }),
  z.strictObject({ type: z.literal('video'), id: z.string(), width: z.int().min(1), height: z.int().min(1), seconds: z.int().min(1).max(60), codecs: z.array(z.string()).min(1) }),
  z.strictObject({ type: z.literal('html'), id: z.string(), markup: z.string().max(2000), fallback: z.string().nullable() }),
])

const LineItem = z.strictObject({
  id: z.int().min(1),
  creative: z.string(),
  priceCents: z.union([z.int().min(1), z.string().regex(/^[0-9]{1,9}$/).transform(Number)]),
  weight: z.number().min(0).max(1).default(1),
  tags: z.array(z.string().trim().toLowerCase().min(1).max(20)).max(10).default([]),
})

export const Campaign = z
  .strictObject({
    id: z.string().regex(/^CMP-[0-9]{6}$/),
    name: Name,
    advertiser: z.strictObject({ name: Name, email: z.email(), phone: z.string().optional() }),
    flight: Flight,
    budget: Money,
    goal: Goal,
    pacing: z.enum(['even', 'fast', 'late']).default('even'),
    targeting: z.strictObject({
      countries: z.array(z.enum(COUNTRIES)).min(1),
      venues: z.array(z.enum(VENUES)).default([...VENUES]),
      hours: z.partialRecord(z.enum(WEEKDAYS), z.array(Hours)).default({}),
    }),
    creatives: z.array(Creative).min(1),
    lineItems: z.array(LineItem).min(1),
    notes: z.string().max(200).nullish(),
  })
  .superRefine(({ creatives, lineItems }, context) => {
    const ids = new Set(creatives.map((creative) => creative.id))
    for (const [n, item] of lineItems.entries()) {
      if (!ids.has(item.creative)) {
        context.addIssue({ code: 'custom', path: ['lineItems', n, 'creative'], message: 'must be the id of a creative' })
      }
    }
  })
  .transform((campaign) => ({ ...campaign, days: campaign.flight.end - campaign.flight.start + 1 }))

export type Campaign = z.output<typeof Campaign>
export type CampaignDocument = z.input<typeof Campaign>
