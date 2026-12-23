import type { Campaign, Flight } from '../ts/campaign.ts'

export type Week = { name: string; days: number; cents: number }

export function isWeekend(day: Temporal.PlainDate): boolean {
  return day.dayOfWeek > 5
}

export function lengthInDays({ start, end }: Flight): number {
  return Temporal.PlainDate.from(start).until(end).days + 1
}

function daysOf(flight: Flight): Temporal.PlainDate[] {
  const start = Temporal.PlainDate.from(flight.start)
  return Array.from({ length: lengthInDays(flight) }, (_, days) => start.add({ days }))
}

/** Cents per ISO week if each flight spreads its budget evenly over its days, without blackouts, and without weekends unless the line is tagged `weekend`. */
export function planWeeks(campaign: Campaign): Week[] {
  const weeks = new Map<string, Week>()
  for (const { flights, blackouts, tags } of campaign.lines) {
    for (const flight of flights) {
      const days = daysOf(flight).filter((day) => (tags.weekend || !isWeekend(day)) && !blackouts.includes(day.toString()))
      const cents = Math.floor(flight.budgetCents / days.length)
      for (const day of days) {
        const name = `${day.yearOfWeek}-W${String(day.weekOfYear).padStart(2, '0')}`
        const week = weeks.get(name)
        if (week === undefined) {
          weeks.set(name, { name, days: 1, cents })
        } else {
          week.days++
          week.cents += cents
        }
      }
    }
  }
  return [...weeks.values()].sort((a, b) => (a.name < b.name ? -1 : 1))
}
