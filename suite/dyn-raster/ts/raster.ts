import { glyph } from './font.ts'

export type Colour = { r: number; g: number; b: number; a: number }
export type RoundedRect = { x: number; y: number; width: number; height: number; radius: number }

export function circle(centreX: number, centreY: number, radius: number): RoundedRect {
  return { x: centreX - radius, y: centreY - radius, width: 2 * radius, height: 2 * radius, radius }
}

export class Canvas {
  readonly width: number
  readonly height: number
  /** RGBA, row by row. */
  readonly pixels: Uint8Array

  constructor(width: number, height: number) {
    this.width = width
    this.height = height
    this.pixels = new Uint8Array(width * height * 4)
  }

  fillGradient(from: Colour, to: Colour, dx: number, dy: number): void {
    const { width, height, pixels } = this
    const length = width * dx + height * dy
    const stepX = Math.floor((dx << 24) / length)
    const stepY = Math.floor((dy << 24) / length)
    let offset = 0
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        const t = (x * stepX + y * stepY) >> 8
        pixels[offset] = from.r + (((to.r - from.r) * t) >> 16)
        pixels[offset + 1] = from.g + (((to.g - from.g) * t) >> 16)
        pixels[offset + 2] = from.b + (((to.b - from.b) * t) >> 16)
        pixels[offset + 3] = 255
        offset += 4
      }
    }
  }

  fillRect(rect: RoundedRect, colour: Colour): void {
    const { x, y, width, height } = rect
    for (let row = 0; row < height; row++) {
      const inset = cornerInset(rect, row)
      this.fillSpan(y + row, x + inset, x + width - inset, colour)
    }
  }

  drawText(x: number, y: number, scale: number, text: string, colour: Colour): void {
    let left = x
    for (const char of text) {
      for (const [row, bits] of glyph(char).entries()) {
        for (let column = 0; column < 5; column++) {
          if (((bits >> (4 - column)) & 1) === 0) continue
          const from = left + column * scale
          for (let line = 0; line < scale; line++) this.fillSpan(y + row * scale + line, from, from + scale, colour)
        }
      }
      left += 6 * scale
    }
  }

  dropShadow(rect: RoundedRect, blur: number, colour: Colour): void {
    const margin = 2 * blur
    const mask = blurredMask(rect, blur, margin)
    const maskWidth = rect.width + 2 * margin
    const maskHeight = rect.height + 2 * margin
    const left = rect.x - margin
    const top = rect.y - margin
    const xEnd = Math.min(left + maskWidth, this.width)
    const yEnd = Math.min(top + maskHeight, this.height)
    for (let py = Math.max(top, 0); py < yEnd; py++) {
      for (let px = Math.max(left, 0); px < xEnd; px++) {
        const coverage = mask[(py - top) * maskWidth + px - left]!
        this.blend((py * this.width + px) * 4, colour, over255(coverage * colour.a))
      }
    }
  }

  /** The new size must be smaller than this one in both directions. */
  shrink(width: number, height: number): Canvas {
    const { pixels } = this
    const out = new Canvas(width, height)
    const stride = this.width * 4
    const stepX = Math.floor((this.width << 16) / width)
    const stepY = Math.floor((this.height << 16) / height)
    let offset = 0
    for (let y = 0; y < height; y++) {
      const sourceY = y * stepY + ((stepY - 65_536) >> 1)
      const weightY = (sourceY >> 8) & 255
      const row = (sourceY >> 16) * stride
      for (let x = 0; x < width; x++) {
        const sourceX = x * stepX + ((stepX - 65_536) >> 1)
        const weightX = (sourceX >> 8) & 255
        const at = row + (sourceX >> 16) * 4
        for (let channel = at; channel < at + 4; channel++) {
          const above = pixels[channel]! * (256 - weightX) + pixels[channel + 4]! * weightX
          const below = pixels[channel + stride]! * (256 - weightX) + pixels[channel + stride + 4]! * weightX
          out.pixels[offset++] = (above * (256 - weightY) + below * weightY + 32_768) >> 16
        }
      }
    }
    return out
  }

  /** The image as PNG stores it before compression: each row after a byte that says it is not filtered. */
  scanlines(): Uint8Array {
    const stride = this.width * 4
    const lines = new Uint8Array((stride + 1) * this.height)
    for (let y = 0; y < this.height; y++) {
      lines.set(this.pixels.subarray(y * stride, (y + 1) * stride), y * (stride + 1) + 1)
    }
    return lines
  }

  private fillSpan(y: number, from: number, to: number, colour: Colour): void {
    if (y < 0 || y >= this.height) return
    const row = y * this.width
    const end = Math.min(to, this.width)
    for (let x = Math.max(from, 0); x < end; x++) this.blend((row + x) * 4, colour, colour.a)
  }

  private blend(offset: number, { r, g, b }: Colour, alpha: number): void {
    const { pixels } = this
    pixels[offset] = over255(r * alpha + pixels[offset]! * (255 - alpha))
    pixels[offset + 1] = over255(g * alpha + pixels[offset + 1]! * (255 - alpha))
    pixels[offset + 2] = over255(b * alpha + pixels[offset + 2]! * (255 - alpha))
  }
}

/** `x / 255` rounded to the nearest integer, for the products of two bytes. */
function over255(x: number): number {
  return (x + 128 + ((x + 128) >> 8)) >> 8
}

/** How many pixels the rounded corners take from either end of a row. */
function cornerInset({ height, radius }: RoundedRect, row: number): number {
  // Twice the distance between the centres of the row and of the corner's circle.
  const distance = Math.max(2 * (radius - row) - 1, 2 * (row - height + radius) + 1)
  if (distance < 0) return 0
  return Math.ceil(radius - Math.sqrt(4 * radius * radius - distance * distance) / 2 - 0.5)
}

function blurredMask(rect: RoundedRect, blur: number, margin: number): Uint8Array {
  const maskWidth = rect.width + 2 * margin
  const maskHeight = rect.height + 2 * margin
  const mask = new Uint8Array(maskWidth * maskHeight)
  for (let row = 0; row < rect.height; row++) {
    const inset = cornerInset(rect, row)
    const start = (row + margin) * maskWidth + margin
    mask.fill(255, start + inset, start + rect.width - inset)
  }
  const rowsDone = new Uint8Array(mask.length)
  for (let pass = 0; pass < 2; pass++) {
    blurRows(mask, rowsDone, maskWidth, blur)
    blurColumns(rowsDone, mask, maskWidth, blur)
  }
  return mask
}

function blurRows(source: Uint8Array, target: Uint8Array, width: number, radius: number): void {
  const reciprocal = Math.floor(65_536 / (2 * radius + 1))
  for (let row = 0; row < source.length; row += width) {
    let sum = 0
    for (let x = 0; x < radius; x++) sum += source[row + x]!
    for (let x = 0; x < width; x++) {
      if (x + radius < width) sum += source[row + x + radius]!
      if (x > radius) sum -= source[row + x - radius - 1]!
      target[row + x] = (sum * reciprocal + 32_768) >> 16
    }
  }
}

/** Keeps one running sum per column, so that memory is read row by row. */
function blurColumns(source: Uint8Array, target: Uint8Array, width: number, radius: number): void {
  const reciprocal = Math.floor(65_536 / (2 * radius + 1))
  const reach = radius * width
  const sums = new Int32Array(width)
  for (let i = 0; i < reach; i++) sums[i % width]! += source[i]!
  for (let row = 0; row < source.length; row += width) {
    for (let x = 0; x < width; x++) {
      let sum = sums[x]!
      if (row + reach < source.length) sum += source[row + reach + x]!
      if (row > reach) sum -= source[row - reach - width + x]!
      sums[x] = sum
      target[row + x] = (sum * reciprocal + 32_768) >> 16
    }
  }
}

/** `lineLength` must stay below 3800, or the sums outgrow 31 bits before they are reduced. */
export function adler32(bytes: Uint8Array, lineLength: number): number {
  let a = 1
  let b = 0
  for (let line = 0; line < bytes.length; line += lineLength) {
    for (let i = line; i < line + lineLength; i++) {
      a += bytes[i]!
      b += a
    }
    a %= 65_521
    b %= 65_521
  }
  return ((b << 16) | a) >>> 0
}

const CRC_TABLE = Uint32Array.from({ length: 256 }, (_, n) => {
  let c = n
  for (let bit = 0; bit < 8; bit++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
  return c
})

export function crc32(bytes: Uint8Array): number {
  let crc = 0xffffffff
  for (const byte of bytes) crc = CRC_TABLE[(crc ^ byte) & 255]! ^ (crc >>> 8)
  return ~crc >>> 0
}
