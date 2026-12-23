import { type ContextFn, formatISO, parseISO } from 'date-fns'

/** A date whose parts are those of UTC. date-fns makes its results of the same class, so it never sees the zone of the machine. */
class UtcDate extends Date {
  getFullYear(): number {
    return this.getUTCFullYear()
  }
  getMonth(): number {
    return this.getUTCMonth()
  }
  getDate(): number {
    return this.getUTCDate()
  }
  getDay(): number {
    return this.getUTCDay()
  }
  getHours(): number {
    return this.getUTCHours()
  }
  getMinutes(): number {
    return this.getUTCMinutes()
  }
  getSeconds(): number {
    return this.getUTCSeconds()
  }
  getMilliseconds(): number {
    return this.getUTCMilliseconds()
  }
  getTimezoneOffset(): number {
    return 0
  }
  setFullYear(...parts: Parameters<Date['setFullYear']>): number {
    return this.setUTCFullYear(...parts)
  }
  setMonth(...parts: Parameters<Date['setMonth']>): number {
    return this.setUTCMonth(...parts)
  }
  setDate(day: number): number {
    return this.setUTCDate(day)
  }
  setHours(...parts: Parameters<Date['setHours']>): number {
    return this.setUTCHours(...parts)
  }
}

const utc: ContextFn<UtcDate> = (value) => new UtcDate(value)

/** From `YYYY-MM-DD`. */
export function parseDay(day: string): Date {
  return parseISO(day, { in: utc })
}

export function formatDay(date: Date): string {
  return formatISO(date, { representation: 'date' })
}
