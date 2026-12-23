import { eachDayOfInterval, getISOWeek, getISOWeekYear, isWeekend } from 'date-fns'
import type { Campaign } from './campaign.ts'
import { formatDay, parseDay } from './days.ts'

export type Week = { name: string; days: number; cents: number }

/** Cents per ISO week if each flight spreads its budget evenly over its days, without blackouts, and without weekends unless the line is tagged `weekend`. */
export function planWeeks(campaign: Campaign): Week[] {
  const weeks = new Map<string, Week>()
  for (const { flights, blackouts, tags } of campaign.lines) {
    for (const flight of flights) {
      const days = eachDayOfInterval({ start: parseDay(flight.start), end: parseDay(flight.end) }).filter(
        (day) => (tags.weekend || !isWeekend(day)) && !blackouts.includes(formatDay(day)),
      )
      const cents = Math.floor(flight.budgetCents / days.length)
      for (const day of days) {
        const name = `${getISOWeekYear(day)}-W${String(getISOWeek(day)).padStart(2, '0')}`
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
