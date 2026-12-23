import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const WIDTH = 256
const HEIGHT = 192
const SPHERES = 40
const LIGHTS = 2
const REFLECTIONS = 3

const NEAR = 1e-6
const FAR = 1000
const AMBIENT = 0.1

class Vector {
  readonly x: number
  readonly y: number
  readonly z: number

  constructor(x: number, y: number, z: number) {
    this.x = x
    this.y = y
    this.z = z
  }

  plus(v: Vector): Vector {
    return new Vector(this.x + v.x, this.y + v.y, this.z + v.z)
  }

  minus(v: Vector): Vector {
    return new Vector(this.x - v.x, this.y - v.y, this.z - v.z)
  }

  times(k: number): Vector {
    return new Vector(this.x * k, this.y * k, this.z * k)
  }

  dot(v: Vector): number {
    return this.x * v.x + this.y * v.y + this.z * v.z
  }

  length(): number {
    return Math.sqrt(this.dot(this))
  }

  unit(): Vector {
    return this.times(1 / this.length())
  }
}

type Ray = { origin: Vector; direction: Vector }
type Material = { colour: Vector; reflects: number }
type Sphere = { centre: Vector; radius: number; material: Material }
type Light = { position: Vector; brightness: number }
type Scene = { camera: Vector; spheres: Sphere[]; lights: Light[] }
type Hit = { point: Vector; normal: Vector; material: Material }

const UP = new Vector(0, 1, 0)
const WHITE = new Vector(1, 1, 1)
const HORIZON = new Vector(0.8, 0.85, 0.9)
const ZENITH = new Vector(0.25, 0.45, 0.8)
const LIGHT_SQUARE: Material = { colour: new Vector(0.9, 0.9, 0.85), reflects: 0.2 }
const DARK_SQUARE: Material = { colour: new Vector(0.15, 0.2, 0.25), reflects: 0.2 }

/** Infinity if the ray misses. */
function distanceToSphere(ray: Ray, sphere: Sphere): number {
  const fromCentre = ray.origin.minus(sphere.centre)
  const b = fromCentre.dot(ray.direction)
  const c = fromCentre.dot(fromCentre) - sphere.radius * sphere.radius
  const discriminant = b * b - c
  if (discriminant < 0) return Infinity
  const root = Math.sqrt(discriminant)
  if (-b - root > NEAR) return -b - root
  if (-b + root > NEAR) return -b + root
  return Infinity
}

function distanceToFloor(ray: Ray): number {
  if (ray.direction.y >= 0) return Infinity
  const distance = -ray.origin.y / ray.direction.y
  return distance > NEAR ? distance : Infinity
}

function findHit(scene: Scene, ray: Ray): Hit | undefined {
  let nearest = FAR
  let sphere: Sphere | undefined
  for (const candidate of scene.spheres) {
    const distance = distanceToSphere(ray, candidate)
    if (distance < nearest) {
      nearest = distance
      sphere = candidate
    }
  }
  const toFloor = distanceToFloor(ray)
  if (toFloor < nearest) {
    const point = ray.origin.plus(ray.direction.times(toFloor))
    const isLight = ((Math.floor(point.x) + Math.floor(point.z)) & 1) === 0
    return { point, normal: UP, material: isLight ? LIGHT_SQUARE : DARK_SQUARE }
  }
  if (sphere === undefined) return undefined
  const point = ray.origin.plus(ray.direction.times(nearest))
  return { point, normal: point.minus(sphere.centre).unit(), material: sphere.material }
}

function skyColour(direction: Vector): Vector {
  const height = Math.max(direction.y, 0)
  return HORIZON.times(1 - height).plus(ZENITH.times(height))
}

/** The light that falls on the point and comes back to the eye without reflections. */
function shade(scene: Scene, hit: Hit, reflected: Vector): Vector {
  let diffuse = AMBIENT
  let highlight = 0
  for (const light of scene.lights) {
    const toLight = light.position.minus(hit.point)
    const distance = toLight.length()
    const direction = toLight.times(1 / distance)
    const facing = hit.normal.dot(direction)
    if (facing <= 0) continue
    const shadowRay = { origin: hit.point, direction }
    if (scene.spheres.some((sphere) => distanceToSphere(shadowRay, sphere) < distance)) continue
    diffuse += light.brightness * facing
    let shine = Math.max(reflected.dot(direction), 0)
    for (let power = 1; power < 32; power *= 2) shine *= shine
    highlight += light.brightness * shine
  }
  return hit.material.colour.times(diffuse).plus(WHITE.times(highlight))
}

function trace(scene: Scene, ray: Ray, reflections: number): Vector {
  const hit = findHit(scene, ray)
  if (hit === undefined) return skyColour(ray.direction)
  const reflected = ray.direction.minus(hit.normal.times(2 * ray.direction.dot(hit.normal)))
  const own = shade(scene, hit, reflected)
  if (reflections === 0) return own
  const seen = trace(scene, { origin: hit.point, direction: reflected }, reflections - 1)
  return own.times(1 - hit.material.reflects).plus(seen.times(hit.material.reflects))
}

function rayThrough(scene: Scene, column: number, row: number): Ray {
  const x = ((2 * (column + 0.5)) / WIDTH - 1) * 0.8
  const y = (1 - (2 * (row + 0.5)) / HEIGHT) * 0.6 - 0.15
  return { origin: scene.camera, direction: new Vector(x, y, 1).unit() }
}

function toByte(channel: number): number {
  return Math.floor(Math.sqrt(Math.min(channel, 1)) * 255 + 0.5)
}

function makeSphere(rng: Rng): Sphere {
  const radius = 0.3 + rng.float() * 0.9
  return {
    centre: new Vector(rng.float() * 16 - 8, radius + rng.float() * 2, rng.float() * 16 - 4),
    radius,
    material: {
      colour: new Vector(0.2 + rng.float() * 0.8, 0.2 + rng.float() * 0.8, 0.2 + rng.float() * 0.8),
      reflects: rng.below(3) === 0 ? 0.7 : 0.1,
    },
  }
}

function makeLight(rng: Rng): Light {
  return {
    position: new Vector(rng.float() * 20 - 10, 6 + rng.float() * 6, rng.float() * 10 - 10),
    brightness: 0.4 + rng.float() * 0.3,
  }
}

function makeScene(rng: Rng): Scene {
  return {
    camera: new Vector(rng.float() * 4 - 2, 2.5, -9),
    spheres: Array.from({ length: SPHERES }, () => makeSphere(rng)),
    lights: Array.from({ length: LIGHTS }, () => makeLight(rng)),
  }
}

run((i) => {
  const scene = makeScene(new Rng(i))
  const hash = new Hash()
  let total = new Vector(0, 0, 0)
  for (let row = 0; row < HEIGHT; row++) {
    for (let column = 0; column < WIDTH; column++) {
      const colour = trace(scene, rayThrough(scene, column, row), REFLECTIONS)
      total = total.plus(colour)
      hash.add((toByte(colour.x) << 16) | (toByte(colour.y) << 8) | toByte(colour.z))
    }
  }
  hash.addFloat(total.x)
  hash.addFloat(total.y)
  hash.addFloat(total.z)
  return hash.value
})
