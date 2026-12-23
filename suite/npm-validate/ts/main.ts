import { Ajv, type JSONSchemaType } from 'ajv'
import Joi from 'joi'
import _ from 'lodash'
import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Booking, COUNTRIES, DEFAULTS, type Settings, type Statement, VENUES, hashStatement, makeBooking, pick } from './bookings.ts'

const ID = '^BK-[0-9]{6}$'
const EMAIL = '^[a-z.]+@[a-z]+\\.com$'

const ajvSchema: JSONSchemaType<Booking> = {
  type: 'object',
  additionalProperties: false,
  required: ['id', 'advertiser', 'startDay', 'endDay', 'budgetCents', 'prices', 'lines', 'settings'],
  properties: {
    id: { type: 'string', pattern: ID },
    advertiser: {
      type: 'object',
      additionalProperties: false,
      required: ['name', 'email'],
      properties: { name: { type: 'string', minLength: 1, maxLength: 40 }, email: { type: 'string', pattern: EMAIL } },
    },
    startDay: { type: 'integer', minimum: 0, maximum: 730 },
    endDay: { type: 'integer', minimum: 0, maximum: 730 },
    budgetCents: { type: 'integer', minimum: 1, maximum: 1_000_000_000 },
    prices: { type: 'object', required: [], minProperties: 1, propertyNames: { enum: COUNTRIES }, additionalProperties: { type: 'integer', minimum: 1 } },
    lines: {
      type: 'array',
      minItems: 1,
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['venue', 'width', 'height', 'hours'],
        properties: {
          venue: { type: 'string', enum: VENUES },
          width: { type: 'integer', minimum: 1, maximum: 7680 },
          height: { type: 'integer', minimum: 1, maximum: 7680 },
          hours: { type: 'array', minItems: 1, items: { type: 'integer', minimum: 0, maximum: 23 } },
        },
      },
    },
    settings: {
      type: 'object',
      additionalProperties: false,
      properties: {
        pacing: {
          type: 'object',
          nullable: true,
          additionalProperties: false,
          properties: { mode: { type: 'string', nullable: true }, dailyCapCents: { type: 'integer', minimum: 0, nullable: true } },
        },
        report: {
          type: 'object',
          nullable: true,
          additionalProperties: false,
          properties: { weekly: { type: 'boolean', nullable: true }, recipients: { type: 'array', items: { type: 'string' }, nullable: true } },
        },
      },
    },
    notes: { type: 'string', maxLength: 200, nullable: true },
  },
}

const joiSchema = Joi.object({
  id: Joi.string().pattern(new RegExp(ID)).required(),
  advertiser: Joi.object({
    name: Joi.string().min(1).max(40).required(),
    email: Joi.string().pattern(new RegExp(EMAIL)).required(),
  }).required(),
  startDay: Joi.number().integer().min(0).max(730).required(),
  endDay: Joi.number().integer().min(0).max(730).required(),
  budgetCents: Joi.number().integer().min(1).max(1_000_000_000).required(),
  prices: Joi.object()
    .pattern(Joi.string().valid(...COUNTRIES), Joi.number().integer().min(1))
    .min(1)
    .required(),
  lines: Joi.array()
    .min(1)
    .items(
      Joi.object({
        venue: Joi.string()
          .valid(...VENUES)
          .required(),
        width: Joi.number().integer().min(1).max(7680).required(),
        height: Joi.number().integer().min(1).max(7680).required(),
        hours: Joi.array().min(1).items(Joi.number().integer().min(0).max(23)).required(),
      }),
    )
    .required(),
  settings: Joi.object({
    pacing: Joi.object({ mode: Joi.string(), dailyCapCents: Joi.number().integer().min(0) }),
    report: Joi.object({ weekly: Joi.boolean(), recipients: Joi.array().items(Joi.string()) }),
  }).required(),
  notes: Joi.string().max(200),
})

/** The booking with one mistake in it. */
function spoil(rng: Rng, booking: Booking): unknown {
  switch (rng.below(8)) {
    case 0:
      return _.omit(booking, pick(rng, ['id', 'advertiser', 'budgetCents', 'lines']))
    case 1:
      return { ...booking, budgetCents: String(booking.budgetCents) }
    case 2:
      return { ...booking, endDay: 800 + rng.below(100) }
    case 3:
      return { ...booking, prices: { ...booking.prices, XX: 5 } }
    case 4:
      return { ...booking, id: booking.id.toLowerCase(), advertiser: { ...booking.advertiser, email: 'nobody' } }
    case 5:
      return { ...booking, lines: [] }
    case 6:
      return { ...booking, lines: booking.lines.map((line) => ({ ...line, venue: 'moon', hours: [...line.hours, 24] })) }
    default:
      return { ...booking, colour: 'red' }
  }
}

function makeStatements(bookings: Booking[]): Statement[] {
  const statements = _.map(_.groupBy(bookings, 'advertiser.name'), (group, advertiser) => ({
    advertiser,
    bookings: group.length,
    budgetCents: _.sumBy(group, 'budgetCents'),
    countries: _.uniq(_.flatMap(group, (booking) => _.keys(booking.prices))).sort(),
    venues: _.countBy(
      _.flatMap(group, (booking) => booking.lines),
      'venue',
    ),
    settings: _.merge({}, DEFAULTS, ..._.map(group, 'settings')) as Settings,
  }))
  return _.orderBy(statements, ['budgetCents', 'advertiser'], ['desc', 'asc'])
}

const BOOKINGS = 20_000
const BATCH = 6000
const JOI_BATCH = 700

const validate = new Ajv({ allErrors: true }).compile(ajvSchema)
const setup = new Rng(1)
const bookings = Array.from({ length: BOOKINGS }, (__, n) => {
  const booking = makeBooking(setup, n)
  return setup.below(6) === 0 ? spoil(setup, booking) : booking
})

run((i) => {
  const hash = new Hash()
  const from = new Rng(i).below(BOOKINGS - BATCH)
  const valid: Booking[] = []
  for (const [n, booking] of bookings.slice(from, from + BATCH).entries()) {
    const isValid = validate(booking)
    if (isValid) {
      valid.push(booking)
    } else {
      hash.add(n)
      for (const { instancePath, keyword } of validate.errors ?? []) {
        hash.addString(instancePath)
        hash.addString(keyword)
      }
    }
    if (n >= JOI_BATCH) continue

    const { error } = joiSchema.validate(booking, { abortEarly: false, convert: false })
    if (isValid !== (error === undefined)) throw new Error(`ajv and joi disagree on booking ${from + n}`)
    for (const { path, type } of error?.details ?? []) {
      hash.addString(path.join('.'))
      hash.addString(type)
    }
  }
  for (const statement of makeStatements(valid)) hashStatement(hash, statement)
  return hash.value
})
