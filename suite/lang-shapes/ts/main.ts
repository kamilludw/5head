import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos, sin } from '../../lib/ts/math.ts'

const SHAPES = 300_000
const DRIFTS = 64
const SAMPLES = 200_000
const WORLD = 4000
const WINDOW = 2000
const PI = 3.141592653589793

const Kind = {
  Rectangle: 0,
  Circle: 1,
  Ellipse: 2,
  Triangle: 3,
  Ring: 4,
  Capsule: 5,
  RoundedRectangle: 6,
  Polygon: 7,
} as const
type Kind = (typeof Kind)[keyof typeof Kind]
const KINDS = 8

type Point = { x: number; y: number }
type Bounds = { minX: number; minY: number; maxX: number; maxY: number }

interface Shape {
  readonly kind: Kind
  area(): number
  bounds(): Bounds
  contains(x: number, y: number): boolean
  moveBy(dx: number, dy: number): void
}

class Rectangle implements Shape {
  readonly kind = Kind.Rectangle
  private x: number
  private y: number
  private readonly width: number
  private readonly height: number

  constructor(x: number, y: number, width: number, height: number) {
    this.x = x
    this.y = y
    this.width = width
    this.height = height
  }

  area(): number {
    return this.width * this.height
  }

  bounds(): Bounds {
    return { minX: this.x, minY: this.y, maxX: this.x + this.width, maxY: this.y + this.height }
  }

  contains(x: number, y: number): boolean {
    return x >= this.x && x <= this.x + this.width && y >= this.y && y <= this.y + this.height
  }

  moveBy(dx: number, dy: number): void {
    this.x += dx
    this.y += dy
  }
}

class Circle implements Shape {
  readonly kind = Kind.Circle
  private x: number
  private y: number
  private readonly radius: number

  constructor(x: number, y: number, radius: number) {
    this.x = x
    this.y = y
    this.radius = radius
  }

  area(): number {
    return PI * this.radius * this.radius
  }

  bounds(): Bounds {
    const { x, y, radius } = this
    return { minX: x - radius, minY: y - radius, maxX: x + radius, maxY: y + radius }
  }

  contains(x: number, y: number): boolean {
    const dx = x - this.x
    const dy = y - this.y
    return dx * dx + dy * dy <= this.radius * this.radius
  }

  moveBy(dx: number, dy: number): void {
    this.x += dx
    this.y += dy
  }
}

class Ellipse implements Shape {
  readonly kind = Kind.Ellipse
  private x: number
  private y: number
  private readonly radiusX: number
  private readonly radiusY: number

  constructor(x: number, y: number, radiusX: number, radiusY: number) {
    this.x = x
    this.y = y
    this.radiusX = radiusX
    this.radiusY = radiusY
  }

  area(): number {
    return PI * this.radiusX * this.radiusY
  }

  bounds(): Bounds {
    const { x, y, radiusX, radiusY } = this
    return { minX: x - radiusX, minY: y - radiusY, maxX: x + radiusX, maxY: y + radiusY }
  }

  contains(x: number, y: number): boolean {
    const dx = (x - this.x) / this.radiusX
    const dy = (y - this.y) / this.radiusY
    return dx * dx + dy * dy <= 1
  }

  moveBy(dx: number, dy: number): void {
    this.x += dx
    this.y += dy
  }
}

/** Twice the signed area of the triangle a, b, (x, y). */
function cross(a: Point, b: Point, x: number, y: number): number {
  return (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)
}

class Triangle implements Shape {
  readonly kind = Kind.Triangle
  private readonly a: Point
  private readonly b: Point
  private readonly c: Point

  constructor(a: Point, b: Point, c: Point) {
    this.a = a
    this.b = b
    this.c = c
  }

  area(): number {
    return Math.abs(cross(this.a, this.b, this.c.x, this.c.y)) / 2
  }

  bounds(): Bounds {
    const { a, b, c } = this
    return {
      minX: Math.min(a.x, b.x, c.x),
      minY: Math.min(a.y, b.y, c.y),
      maxX: Math.max(a.x, b.x, c.x),
      maxY: Math.max(a.y, b.y, c.y),
    }
  }

  contains(x: number, y: number): boolean {
    const ab = cross(this.a, this.b, x, y)
    const bc = cross(this.b, this.c, x, y)
    const ca = cross(this.c, this.a, x, y)
    return (ab >= 0 && bc >= 0 && ca >= 0) || (ab <= 0 && bc <= 0 && ca <= 0)
  }

  moveBy(dx: number, dy: number): void {
    for (const corner of [this.a, this.b, this.c]) {
      corner.x += dx
      corner.y += dy
    }
  }
}

class Ring implements Shape {
  readonly kind = Kind.Ring
  private x: number
  private y: number
  private readonly outer: number
  private readonly inner: number

  constructor(x: number, y: number, outer: number, inner: number) {
    this.x = x
    this.y = y
    this.outer = outer
    this.inner = inner
  }

  area(): number {
    return PI * (this.outer * this.outer - this.inner * this.inner)
  }

  bounds(): Bounds {
    const { x, y, outer } = this
    return { minX: x - outer, minY: y - outer, maxX: x + outer, maxY: y + outer }
  }

  contains(x: number, y: number): boolean {
    const dx = x - this.x
    const dy = y - this.y
    const square = dx * dx + dy * dy
    return square <= this.outer * this.outer && square >= this.inner * this.inner
  }

  moveBy(dx: number, dy: number): void {
    this.x += dx
    this.y += dy
  }
}

class Capsule implements Shape {
  readonly kind = Kind.Capsule
  private x: number
  private y: number
  /** From one end of the segment to the other; never negative. */
  private readonly alongX: number
  private readonly alongY: number
  private readonly radius: number

  constructor(x: number, y: number, alongX: number, alongY: number, radius: number) {
    this.x = x
    this.y = y
    this.alongX = alongX
    this.alongY = alongY
    this.radius = radius
  }

  area(): number {
    const length = Math.sqrt(this.alongX * this.alongX + this.alongY * this.alongY)
    return PI * this.radius * this.radius + 2 * this.radius * length
  }

  bounds(): Bounds {
    const { x, y, alongX, alongY, radius } = this
    return { minX: x - radius, minY: y - radius, maxX: x + alongX + radius, maxY: y + alongY + radius }
  }

  contains(x: number, y: number): boolean {
    const { alongX, alongY, radius } = this
    const dx = x - this.x
    const dy = y - this.y
    const t = (dx * alongX + dy * alongY) / (alongX * alongX + alongY * alongY)
    const nearest = Math.min(Math.max(t, 0), 1)
    const awayX = dx - nearest * alongX
    const awayY = dy - nearest * alongY
    return awayX * awayX + awayY * awayY <= radius * radius
  }

  moveBy(dx: number, dy: number): void {
    this.x += dx
    this.y += dy
  }
}

class RoundedRectangle implements Shape {
  readonly kind = Kind.RoundedRectangle
  private x: number
  private y: number
  private readonly width: number
  private readonly height: number
  private readonly corner: number

  constructor(x: number, y: number, width: number, height: number, corner: number) {
    this.x = x
    this.y = y
    this.width = width
    this.height = height
    this.corner = corner
  }

  area(): number {
    return this.width * this.height - (4 - PI) * this.corner * this.corner
  }

  bounds(): Bounds {
    return { minX: this.x, minY: this.y, maxX: this.x + this.width, maxY: this.y + this.height }
  }

  /** Within `corner` of the rectangle that the centres of the four corner circles span. */
  contains(x: number, y: number): boolean {
    const { corner } = this
    const dx = Math.max(this.x + corner - x, 0, x - (this.x + this.width - corner))
    const dy = Math.max(this.y + corner - y, 0, y - (this.y + this.height - corner))
    return dx * dx + dy * dy <= corner * corner
  }

  moveBy(dx: number, dy: number): void {
    this.x += dx
    this.y += dy
  }
}

class Polygon implements Shape {
  readonly kind = Kind.Polygon
  private readonly corners: Point[]

  constructor(corners: Point[]) {
    this.corners = corners
  }

  area(): number {
    let sum = 0
    let last = this.corners.at(-1)!
    for (const corner of this.corners) {
      sum += last.x * corner.y - corner.x * last.y
      last = corner
    }
    return Math.abs(sum) / 2
  }

  bounds(): Bounds {
    const box = { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity }
    for (const { x, y } of this.corners) {
      box.minX = Math.min(box.minX, x)
      box.minY = Math.min(box.minY, y)
      box.maxX = Math.max(box.maxX, x)
      box.maxY = Math.max(box.maxY, y)
    }
    return box
  }

  contains(x: number, y: number): boolean {
    let inside = false
    let last = this.corners.at(-1)!
    for (const corner of this.corners) {
      if (corner.y > y !== last.y > y && x < ((last.x - corner.x) * (y - corner.y)) / (last.y - corner.y) + corner.x) {
        inside = !inside
      }
      last = corner
    }
    return inside
  }

  moveBy(dx: number, dy: number): void {
    for (const corner of this.corners) {
      corner.x += dx
      corner.y += dy
    }
  }
}

function drawSize(rng: Rng): number {
  return 4 + rng.float() * 36
}

function drawShape(rng: Rng): Shape {
  const kind = rng.below(KINDS) as Kind
  const x = rng.float() * WORLD
  const y = rng.float() * WORLD
  switch (kind) {
    case Kind.Rectangle:
      return new Rectangle(x, y, drawSize(rng), drawSize(rng))
    case Kind.Circle:
      return new Circle(x, y, drawSize(rng))
    case Kind.Ellipse:
      return new Ellipse(x, y, drawSize(rng), drawSize(rng))
    case Kind.Triangle: {
      const b = { x: x + drawSize(rng), y: y + drawSize(rng) }
      const c = { x: x - drawSize(rng), y: y + drawSize(rng) }
      return new Triangle({ x, y }, b, c)
    }
    case Kind.Ring: {
      const outer = drawSize(rng)
      return new Ring(x, y, outer, outer * rng.float())
    }
    case Kind.Capsule:
      return new Capsule(x, y, drawSize(rng), drawSize(rng), drawSize(rng) / 2)
    case Kind.RoundedRectangle: {
      const width = drawSize(rng)
      const height = drawSize(rng)
      return new RoundedRectangle(x, y, width, height, (rng.float() * Math.min(width, height)) / 2)
    }
    case Kind.Polygon: {
      const count = 5 + rng.below(4)
      const corners = Array.from({ length: count }, (_, k) => {
        const angle = (k / count) * 2 * PI
        const distance = drawSize(rng)
        return { x: x + distance * cos(angle), y: y + distance * sin(angle) }
      })
      return new Polygon(corners)
    }
  }
}

function overlap(a: Bounds, b: Bounds): boolean {
  return a.minX <= b.maxX && a.maxX >= b.minX && a.minY <= b.maxY && a.maxY >= b.minY
}

const setup = new Rng(11)
const shapes = Array.from({ length: SHAPES }, () => drawShape(setup))

run((i) => {
  const rng = new Rng(i)
  const drifts = Array.from({ length: DRIFTS }, () => ({ dx: (rng.float() - 0.5) * 8, dy: (rng.float() - 0.5) * 8 }))
  const minX = rng.float() * WINDOW
  const minY = rng.float() * WINDOW
  const window = { minX, minY, maxX: minX + WINDOW, maxY: minY + WINDOW }
  const totals = Array.from({ length: KINDS }, () => ({ count: 0, area: 0, hits: 0 }))

  for (const [j, shape] of shapes.entries()) {
    const { dx, dy } = drifts[j % DRIFTS]!
    shape.moveBy(dx, dy)
    if (!overlap(shape.bounds(), window)) continue
    const total = totals[shape.kind]!
    total.count++
    total.area += shape.area()
  }

  for (let n = 0; n < SAMPLES; n++) {
    const shape = shapes[rng.below(SHAPES)]!
    const box = shape.bounds()
    const x = box.minX + rng.float() * (box.maxX - box.minX)
    const y = box.minY + rng.float() * (box.maxY - box.minY)
    if (shape.contains(x, y)) totals[shape.kind]!.hits++
  }

  const hash = new Hash()
  for (const { count, area, hits } of totals) {
    hash.add(count)
    hash.addFloat(area)
    hash.add(hits)
  }
  return hash.value
})
