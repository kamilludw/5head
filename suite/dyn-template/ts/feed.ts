import type { Rng } from '../../lib/ts/bench.ts'
import type { Screen } from '../../lib/ts/pool.ts'
import type { Value } from './engine.ts'

const NOW = 1_798_000_000
const BRANDS = ['Café "Noir"', "Ben & Søn's", 'Fish <&> Chips', 'Smørrebrød Hús', 'Brød & Co', "L'Été"]
const WEATHER = ['sunny', 'cloudy', 'rain', 'snow', 'fog']
const ALERTS = ['', '', 'Wind > 90 km/h', "Black ice: don't drive", 'Heat & smog']
const PLACES = ['Århus', 'Köln', 'Málaga', 'Bath & Wells', "King's Lynn", 'Tromsø', 'Oslo S', 'Paris-Est', 'Gent']
const DISHES = ['Flat white', 'Mac & cheese', 'Crème brûlée', "Shepherd's pie", 'Soup "du jour"', 'Rösti', 'Bao <spicy>']
const LABELS = ['vegan', 'gluten-free', 'new!', '< 500 kcal']
const PRODUCTS = ['Umbrella', 'Earbuds "Pro"', 'Rain coat', "Men's boots", 'Sun cream 50+', 'Thermos & cup']
const TEAMS = ['Malmö FF', 'Brighton & Hove', "Queen's Park", 'Atlético', 'Brøndby', 'Köln', 'Ajax', 'Cork City']

function pick(rng: Rng, from: string[]): string {
  return from[rng.below(from.length)]!
}

/** `min` to `min + extra` items. */
function list(rng: Rng, min: number, extra: number, item: () => Value): Value[] {
  return Array.from({ length: min + rng.below(extra + 1) }, item)
}

export function makeFeed(rng: Rng): Value {
  return {
    brand: pick(rng, BRANDS),
    now: NOW + rng.below(86_400),
    weather: {
      kind: pick(rng, WEATHER),
      high: rng.below(35) - 5,
      alert: pick(rng, ALERTS),
      days: list(rng, 5, 5, () => ({
        at: NOW + rng.below(10) * 86_400,
        kind: pick(rng, WEATHER),
        high: rng.below(35) - 5,
        low: rng.below(20) - 15,
        rain: rng.below(3) * rng.below(20),
      })),
    },
    departures: list(rng, 6, 6, () => ({
      at: NOW + rng.below(7200),
      line: `${pick(rng, ['IC', 'RE', 'S'])} ${1 + rng.below(99)}`,
      to: pick(rng, PLACES),
      via: list(rng, 0, 3, () => pick(rng, PLACES)),
      platform: 1 + rng.below(24),
      delay: rng.below(3) === 0 ? rng.below(40) : 0,
    })),
    menu: list(rng, 2, 1, () => ({
      title: pick(rng, ['Déjeuner', 'Drinks', 'Sweet & small']),
      dishes: list(rng, 4, 4, () => ({
        name: pick(rng, DISHES),
        price: 250 + rng.below(2500),
        hot: rng.below(4) === 0,
        labels: list(rng, 0, 2, () => pick(rng, LABELS)),
      })),
    })),
    offers: list(rng, 4, 5, () => ({
      sku: rng.below(1_000_000),
      name: pick(rng, PRODUCTS),
      price: 99 + rng.below(150_000),
      was: rng.below(2) * (150_000 + rng.below(100_000)),
      left: rng.below(3) === 0 ? 1 + rng.below(9) : 0,
      ends: NOW + rng.below(1_000_000),
    })),
    fixtures: list(rng, 6, 6, () => ({
      home: pick(rng, TEAMS),
      away: pick(rng, TEAMS),
      at: NOW + rng.below(86_400),
      live: rng.below(3) === 0,
      goals: rng.below(5),
      against: rng.below(5),
      minute: 1 + rng.below(90),
      stake: rng.below(2_000_000),
    })),
  }
}

export function screenScope(s: Screen): Value {
  return {
    screen: {
      code: s.code,
      name: s.name,
      city: s.city,
      venue: s.venue,
      width: s.width,
      height: s.height,
      portrait: s.height > s.width,
      tags: s.tags,
    },
  }
}
