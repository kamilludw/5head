import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { type Screen, makePool } from '../../lib/ts/pool.ts'
import { Canvas, type Colour, adler32, circle, crc32 } from './raster.ts'

const WIDTH = 1280
const HEIGHT = 720
const WHITE: Colour = { r: 255, g: 255, b: 255, a: 255 }
const INK: Colour = { r: 24, g: 26, b: 38, a: 255 }
const SHADOW: Colour = { r: 0, g: 0, b: 0, a: 150 }
const PRODUCTS = ['UMBRELLA', 'RAIN COAT', 'BOOTS & CO', 'SUN CREAM', 'THERMOS', 'EARBUDS', 'SCARF', 'LEMONADE']

function makeColour(rng: Rng, a: number): Colour {
  return { r: rng.below(256), g: rng.below(256), b: rng.below(256), a }
}

function makeScene(rng: Rng, screen: Screen): Canvas {
  const canvas = new Canvas(WIDTH, HEIGHT)
  canvas.fillGradient(makeColour(rng, 255), makeColour(rng, 255), rng.below(4), 1 + rng.below(3))
  for (let n = 0; n < 16; n++) {
    const shape = circle(rng.below(WIDTH), rng.below(HEIGHT), 20 + rng.below(180))
    canvas.fillRect(shape, makeColour(rng, 20 + rng.below(60)))
  }
  const city = screen.city.toUpperCase()
  canvas.drawText(66, 46, 8, city, SHADOW)
  canvas.drawText(60, 40, 8, city, WHITE)
  for (let n = 0; n < 3; n++) drawCard(canvas, rng, 60 + n * 400, 150 + rng.below(30))
  canvas.fillRect({ x: 40, y: 640, width: WIDTH - 80, height: 50, radius: 12 }, SHADOW)
  canvas.drawText(60, 655, 3, `${screen.name.toUpperCase()} - ${screen.code} - OPEN ${screen.openHour}-${screen.closeHour}!`, WHITE)
  return canvas
}

function drawCard(canvas: Canvas, rng: Rng, x: number, y: number): void {
  const card = { x, y, width: 360, height: 420, radius: 8 + rng.below(40) }
  const accent = makeColour(rng, 255)
  canvas.dropShadow({ ...card, x: x + 8, y: y + 12 }, 6 + rng.below(12), SHADOW)
  canvas.fillRect(card, { ...WHITE, a: 225 })
  canvas.fillRect({ x: x + 30, y: y + 90, width: 300, height: 160, radius: 16 }, accent)
  canvas.drawText(x + 30, y + 40, 5, PRODUCTS[rng.below(PRODUCTS.length)]!, INK)
  canvas.drawText(x + 30, y + 280, 8, `€${1 + rng.below(99)}.${10 + rng.below(90)}`, INK)
  canvas.drawText(x + 30, y + 365, 3, `ONLY ${1 + rng.below(20)} LEFT`, accent)
  canvas.fillRect(circle(x + 325, y + 220, 55), { r: 214, g: 30, b: 48, a: 240 })
  canvas.drawText(x + 279, y + 206, 4, `-${10 + rng.below(80)}%`, WHITE)
}

const pool = makePool(1000, 1)

run((i) => {
  const rng = new Rng(i)
  const image = makeScene(rng, pool[rng.below(pool.length)]!).shrink(800, 450)
  const lines = image.scanlines()
  const hash = new Hash()
  hash.add(adler32(lines, 1 + image.width * 4))
  hash.add(crc32(lines))
  return hash.value
})
