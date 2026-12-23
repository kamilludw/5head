// Writes the tree that cli-search reads. Usage, from the repository: bun suite/cli-search/make-input.ts
import { mkdirSync, rmSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'
import { Rng } from '../lib/ts/bench.ts'

const TREE = 'out/cli-search/tree'
const FILES = 2000
const REGIONS = ['north', 'north-east', 'north.old', 'south', 'west', 'West', '.cache']
const PARTS = ['player', 'proxy', 'sync', 'display', 'audit', 'player-2']
const WORDS = ['battery', 'error', 'offline', 'overheated', 'reboot', 'retry', 'signature', 'timeout']
const NEAR_MISSES = ['errors', 'retry_count', 'timeouts', 'Error', 'signatures', 'x_reboot', 'battery2']
const FILLER = ['screen', 'playlist', 'loaded', 'in', 'ms', 'campaign', 'started', 'slot', 'next', 'cache', 'hit', 'for', 'creative', 'frame', 'rendered', 'after', 'network', 'check', 'passed', 'queue', 'size', 'Zürich', 'Malmö', '→', '☕', 'volume', 'set', 'to', 'clock', 'offset']

const rng = new Rng(1)

function pick(from: string[]): string {
  return from[rng.below(from.length)]!
}

function makePath(n: number): string {
  const file = `${rng.below(100) === 0 ? '.' : ''}${pick(PARTS)}-${n}.${pick(['log', 'txt', 'conf'])}`
  const directories = [pick(REGIONS), `site-${rng.below(60)}`, pick(PARTS), `day-${rng.below(7)}`]
  return [...directories.slice(0, rng.below(5)), file].join('/')
}

function makeWord(): string {
  const chance = rng.below(400)
  if (chance < 2) return `${pick(['', '(', 'last-', '"'])}${pick(WORDS)}${pick(['', ':', '-after', '"', '.'])}`
  if (chance < 8) return pick(NEAR_MISSES)
  return chance < 80 ? String(rng.below(5000)) : pick(FILLER)
}

function makeText(): string {
  const lines = Array.from({ length: rng.below(91) }, () => {
    const time = `${String(rng.below(24)).padStart(2, '0')}:${String(rng.below(60)).padStart(2, '0')}`
    return [time, ...Array.from({ length: 4 + rng.below(12) }, makeWord)].join(' ')
  })
  // Every tenth file lacks the last line break.
  return lines.join('\n') + (lines.length > 0 && rng.below(10) !== 0 ? '\n' : '')
}

rmSync(TREE, { recursive: true, force: true })
for (let n = 0; n < FILES; n++) {
  const path = `${TREE}/${makePath(n)}`
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, rng.below(40) === 0 ? `PK\0${makeText()}` : makeText())
}
