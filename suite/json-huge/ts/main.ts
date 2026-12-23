import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, VENUES, makePool } from '../../lib/ts/pool.ts'
import { type Catalogue, DAYPARTS, type Network, type Panel, type Photo, type Site, parseCatalogue } from './catalogue.ts'
import { type Query, makeReport } from './report.ts'

const SITES_PER_NETWORK = 160
const NETWORKS = ['Nordlicht Außenwerbung', 'Café Média', 'Gebrüder "Groß" & Söhne', 'Österreich Plakat', 'Señal Urbana', 'Tromsø Skjerm', 'Big Screen 🎬 Co', 'Škoda & Čapek']
const LABELS = ['Foyer – north', 'Główne wejście', 'Lift "B"', 'Quai n° 4', 'Food court ☕', 'Übergang Süd', 'Rolltreppe ↑', 'Kassen 1/2']
const NOTES = ['Ring "Haus C",\nthen ask for Zoë.', 'Path: C:\\signage\\player', 'Ladder needed\t(3 m)', 'Clé à la réception', 'Gate closes at 18:00', 'Пропуск нужен']

function pick(rng: Rng, from: readonly string[]): string {
  return from[rng.below(from.length)]!
}

function makeCatalogue(pool: Screen[]): Catalogue {
  const rng = new Rng(2)
  const networks: Network[] = []
  for (let n = 0; n * SITES_PER_NETWORK < pool.length; n++) {
    const screens = pool.slice(n * SITES_PER_NETWORK, (n + 1) * SITES_PER_NETWORK)
    networks.push({
      id: n + 1,
      name: `${pick(rng, NETWORKS)} ${n + 1}`,
      contact: {
        email: `sales${n + 1}@example.com`,
        phone: rng.below(3) === 0 ? null : `+00 ${100_000 + rng.below(900_000)}`,
      },
      sites: screens.map((screen) => makeSite(rng, screen)),
    })
  }
  return { owner: 'Überblick "Alles" \\ Tout', generatedAt: 1_798_000_000, networks }
}

function makeSite(rng: Rng, s: Screen): Site {
  return {
    ref: `SITE-${s.id}`,
    address: {
      street: s.name,
      zip: rng.below(4) === 0 ? null : String(10_000 + rng.below(90_000)),
      city: s.city,
      country: s.country,
    },
    venue: s.venue,
    position: [Math.floor(s.lat * 1_000_000), Math.floor(s.lon * 1_000_000)],
    notes: rng.below(3) === 0 ? pick(rng, NOTES) : null,
    panels: Array.from({ length: 1 + rng.below(3) }, (_, p) => makePanel(rng, s, p + 1)),
  }
}

function makePanel(rng: Rng, s: Screen, number: number): Panel {
  const panel: Panel = {
    code: `${s.code}-${number}`,
    label: rng.below(3) === 0 ? null : pick(rng, LABELS),
    size: [s.width, s.height],
    audio: rng.below(5) === 0,
    installed: rng.below(4) === 0 ? null : `20${10 + rng.below(16)}-0${1 + rng.below(9)}-${10 + rng.below(19)}`,
    hours: Array.from({ length: 7 }, () => [rng.below(9), 18 + rng.below(7)]),
    rates: DAYPARTS.filter(() => rng.below(4) !== 0).map((daypart) => ({
      daypart,
      cpm: s.floorCents + rng.below(1500),
      minSpend: rng.below(2) === 0 ? null : rng.below(200_000),
    })),
    weekly: s.weeklyImpressions + rng.below(50_000),
    blocked: Array.from({ length: rng.below(5) }, () => rng.below(24)),
    tags: s.tags,
  }
  if (rng.below(3) !== 0) panel.photos = Array.from({ length: 1 + rng.below(3) }, (_, p) => makePhoto(rng, panel.code, p + 1))
  return panel
}

function makePhoto(rng: Rng, code: string, number: number): Photo {
  return {
    url: `https://img.example.com/${code}/${number}.jpg?v=${rng.below(1000)}`,
    width: 400 * (1 + rng.below(4)),
    height: 300 * (1 + rng.below(4)),
  }
}

function drawQuery(rng: Rng): Query {
  return {
    minWeekly: rng.below(100_000),
    excludedVenue: pick(rng, VENUES),
    budget: rng.below(100_000),
    markupPct: rng.below(40),
  }
}

const encoder = new TextEncoder()

const source = JSON.stringify(makeCatalogue(makePool(8000, 1)))

run((i) => {
  const query = drawQuery(new Rng(i))
  const report = makeReport(parseCatalogue(source), query)
  const hash = new Hash()
  const bytes = encoder.encode(JSON.stringify(report))
  if (i % 8 === 7) hash.addBytes(bytes)
  else hash.add(bytes.length)
  return hash.value
})
