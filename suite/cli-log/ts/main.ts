import { readFileSync } from 'node:fs'

const STATUSES = ['ok', 'failed', 'skipped'] as const
type Status = (typeof STATUSES)[number]

type Play = {
  hour: number
  screen: string
  campaign: string
  shownMs: number
  loadMs: number
  status: Status
}

type ScreenStats = { screen: string; plays: number; failed: number; shownMs: number }
type CampaignStats = { campaign: string; plays: number; shownMs: number; screens: Set<string> }

class Summary {
  lines = 0
  unreadable = 0
  readonly statuses: Record<Status, number> = { ok: 0, failed: 0, skipped: 0 }
  readonly playsPerHour: number[] = Array.from({ length: 24 }, () => 0)
  readonly loadsMs: number[] = []
  readonly screens = new Map<string, ScreenStats>()
  readonly campaigns = new Map<string, CampaignStats>()

  add(line: string): void {
    this.lines++
    const play = parsePlay(line)
    if (play === undefined) {
      this.unreadable++
      return
    }
    this.statuses[play.status]++
    this.playsPerHour[play.hour]!++
    this.loadsMs.push(play.loadMs)

    let screen = this.screens.get(play.screen)
    if (screen === undefined) {
      screen = { screen: play.screen, plays: 0, failed: 0, shownMs: 0 }
      this.screens.set(play.screen, screen)
    }
    screen.plays++
    screen.shownMs += play.shownMs
    if (play.status === 'failed') screen.failed++

    let campaign = this.campaigns.get(play.campaign)
    if (campaign === undefined) {
      campaign = { campaign: play.campaign, plays: 0, shownMs: 0, screens: new Set() }
      this.campaigns.set(play.campaign, campaign)
    }
    campaign.plays++
    campaign.shownMs += play.shownMs
    campaign.screens.add(play.screen)
  }
}

function parsePlay(line: string): Play | undefined {
  const fields = line.split(' ')
  if (fields.length !== 6) return undefined
  const [time, screen, campaign, shown, load, statusText] = fields as [string, string, string, string, string, string]
  if (time.length !== 24) return undefined
  const hour = parseWhole(time.slice(11, 13))
  const shownMs = parseWhole(shown)
  const loadMs = parseWhole(load)
  const status = STATUSES.find((known) => known === statusText)
  if (hour === undefined || hour > 23 || shownMs === undefined || loadMs === undefined || status === undefined) return undefined
  return { hour, screen, campaign, shownMs, loadMs, status }
}

function parseWhole(text: string): number | undefined {
  if (text === '') return undefined
  let value = 0
  for (let i = 0; i < text.length; i++) {
    const digit = text.charCodeAt(i) - 48
    if (digit < 0 || digit > 9) return undefined
    value = value * 10 + digit
  }
  return value
}

function formatCount(n: number): string {
  let rest = String(n)
  let groups = ''
  while (rest.length > 3) {
    groups = `,${rest.slice(-3)}${groups}`
    rest = rest.slice(0, -3)
  }
  return rest + groups
}

function formatDuration(ms: number): string {
  const seconds = Math.floor(ms / 1000)
  const twoDigits = (n: number) => String(n).padStart(2, '0')
  return `${Math.floor(seconds / 3600)}:${twoDigits(Math.floor(seconds / 60) % 60)}:${twoDigits(seconds % 60)}`
}

/** One decimal, rounded half up. */
function formatPercent(part: number, whole: number): string {
  const tenths = Math.floor((part * 2000 + whole) / (whole * 2))
  return `${Math.floor(tenths / 10)}.${tenths % 10}%`
}

function compareNames(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

function formatReport({ lines, unreadable, statuses, playsPerHour, loadsMs, screens, campaigns }: Summary): string {
  const plays = lines - unreadable
  const out = [`${formatCount(lines)} lines, ${formatCount(plays)} plays, ${formatCount(unreadable)} unreadable`]
  out.push(STATUSES.map((status) => `${status} ${formatCount(statuses[status])}`).join(', '))

  loadsMs.sort((a, b) => a - b)
  const percentiles = [50, 90, 95, 99, 100].map((p) => `p${p} ${loadsMs[Math.ceil((p * plays) / 100) - 1] ?? 0}`)
  out.push(`load time in ms: ${percentiles.join(', ')}`)

  out.push('', 'Plays per hour')
  const busiest = Math.max(...playsPerHour, 1)
  for (const [hour, count] of playsPerHour.entries()) {
    out.push(`  ${String(hour).padStart(2, '0')} ${formatCount(count).padStart(7)} ${'#'.repeat(Math.floor((count * 40) / busiest))}`)
  }

  const byScreen = [...screens.values()]
  const totalShownMs = byScreen.reduce((sum, s) => sum + s.shownMs, 0)
  byScreen.sort((a, b) => b.shownMs - a.shownMs || compareNames(a.screen, b.screen))
  out.push('', `Top screens of ${screens.size}`)
  for (const s of byScreen.slice(0, 10)) {
    out.push(`  ${s.screen.padEnd(12)} ${formatCount(s.plays).padStart(7)} plays ${formatDuration(s.shownMs).padStart(10)} ${formatPercent(s.shownMs, totalShownMs).padStart(6)}`)
  }

  const byCampaign = [...campaigns.values()]
  byCampaign.sort((a, b) => b.shownMs - a.shownMs || compareNames(a.campaign, b.campaign))
  out.push('', `Top campaigns of ${campaigns.size}`)
  for (const c of byCampaign.slice(0, 10)) {
    out.push(`  ${c.campaign.padEnd(12)} ${formatCount(c.plays).padStart(7)} plays ${formatDuration(c.shownMs).padStart(10)} ${formatPercent(c.shownMs, totalShownMs).padStart(6)} on ${c.screens.size} screens`)
  }

  const worst = byScreen.filter((s) => s.plays >= 100)
  worst.sort((a, b) => b.failed * a.plays - a.failed * b.plays || compareNames(a.screen, b.screen))
  out.push('', 'Least reliable screens')
  for (const s of worst.slice(0, 10)) {
    out.push(`  ${s.screen.padEnd(12)} ${formatCount(s.failed).padStart(7)} of ${formatCount(s.plays)} failed, ${formatPercent(s.failed, s.plays)}`)
  }
  return out.join('\n')
}

const path = process.argv[2]
if (path === undefined) throw new Error('usage: cli-log <file>')
const summary = new Summary()
const lines = readFileSync(path, 'utf8').split('\n')
// The last line ends in a line break too.
if (lines.at(-1) === '') lines.pop()
for (const line of lines) summary.add(line)
console.log(formatReport(summary))
