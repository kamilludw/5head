import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const BODIES = 300
const STEPS = 80
const DT = 0.001
const SOFTENING = 0.01

type Body = {
  x: number
  y: number
  z: number
  vx: number
  vy: number
  vz: number
  mass: number
}

function makeBodies(rng: Rng): Body[] {
  const bodies: Body[] = Array.from({ length: BODIES }, () => ({
    x: rng.float() * 20 - 10,
    y: rng.float() * 20 - 10,
    z: rng.float() * 20 - 10,
    vx: rng.float() - 0.5,
    vy: rng.float() - 0.5,
    vz: rng.float() - 0.5,
    mass: 0.1 + rng.float(),
  }))
  let px = 0
  let py = 0
  let pz = 0
  for (const b of bodies) {
    px += b.vx * b.mass
    py += b.vy * b.mass
    pz += b.vz * b.mass
  }
  const first = bodies[0]!
  first.vx -= px / first.mass
  first.vy -= py / first.mass
  first.vz -= pz / first.mass
  return bodies
}

function advance(bodies: Body[]): void {
  for (let i = 0; i < bodies.length; i++) {
    const a = bodies[i]!
    for (let j = i + 1; j < bodies.length; j++) {
      const b = bodies[j]!
      const dx = a.x - b.x
      const dy = a.y - b.y
      const dz = a.z - b.z
      const d2 = dx * dx + dy * dy + dz * dz + SOFTENING
      const pull = DT / (d2 * Math.sqrt(d2))
      a.vx -= dx * b.mass * pull
      a.vy -= dy * b.mass * pull
      a.vz -= dz * b.mass * pull
      b.vx += dx * a.mass * pull
      b.vy += dy * a.mass * pull
      b.vz += dz * a.mass * pull
    }
  }
  for (const b of bodies) {
    b.x += DT * b.vx
    b.y += DT * b.vy
    b.z += DT * b.vz
  }
}

function energy(bodies: Body[]): number {
  let sum = 0
  for (let i = 0; i < bodies.length; i++) {
    const a = bodies[i]!
    sum += 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz)
    for (let j = i + 1; j < bodies.length; j++) {
      const b = bodies[j]!
      const dx = a.x - b.x
      const dy = a.y - b.y
      const dz = a.z - b.z
      sum -= (a.mass * b.mass) / Math.sqrt(dx * dx + dy * dy + dz * dz + SOFTENING)
    }
  }
  return sum
}

run((i) => {
  const bodies = makeBodies(new Rng(i))
  const hash = new Hash()
  hash.addFloat(energy(bodies))
  for (let step = 0; step < STEPS; step++) advance(bodies)
  hash.addFloat(energy(bodies))
  for (const b of bodies) {
    hash.addFloat(b.x)
    hash.addFloat(b.y)
    hash.addFloat(b.z)
  }
  return hash.value
})
