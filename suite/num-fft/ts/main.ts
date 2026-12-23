import { Hash, Rng, run } from '../../lib/ts/bench.ts'
import { cos, sin } from '../../lib/ts/math.ts'

const SIGNAL = 65_536
const MATRIX = 256
const BLOCK = 64

class Fft {
  private readonly size: number
  private readonly cosines: Float64Array
  private readonly sines: Float64Array

  /** `size` must be a power of two. */
  constructor(size: number) {
    this.size = size
    this.cosines = new Float64Array(size / 2)
    this.sines = new Float64Array(size / 2)
    for (let k = 0; k < size / 2; k++) {
      const angle = (6.283185307179586 * k) / size
      this.cosines[k] = cos(angle)
      this.sines[k] = sin(angle)
    }
  }

  forward(re: Float64Array, im: Float64Array): void {
    this.transform(re, im, -1)
  }

  inverse(re: Float64Array, im: Float64Array): void {
    this.transform(re, im, 1)
    for (let k = 0; k < this.size; k++) {
      re[k]! /= this.size
      im[k]! /= this.size
    }
  }

  private transform(re: Float64Array, im: Float64Array, sign: number): void {
    const n = this.size
    reverseBits(re)
    reverseBits(im)
    for (let half = 1; half < n; half *= 2) {
      const stride = n / (2 * half)
      for (let start = 0; start < n; start += 2 * half) {
        for (let k = 0; k < half; k++) {
          const wr = this.cosines[k * stride]!
          const wi = sign * this.sines[k * stride]!
          const a = start + k
          const b = a + half
          const tr = wr * re[b]! - wi * im[b]!
          const ti = wr * im[b]! + wi * re[b]!
          re[b] = re[a]! - tr
          im[b] = im[a]! - ti
          re[a]! += tr
          im[a]! += ti
        }
      }
    }
  }
}

/** Moves every element to the index with its bits in reverse order. */
function reverseBits(values: Float64Array): void {
  const n = values.length
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1
    while ((j & bit) !== 0) {
      j ^= bit
      bit >>= 1
    }
    j |= bit
    if (i < j) {
      const swapped = values[i]!
      values[i] = values[j]!
      values[j] = swapped
    }
  }
}

function lowPass(fft: Fft, re: Float64Array, cutoff: number): void {
  const im = new Float64Array(re.length)
  fft.forward(re, im)
  for (let k = cutoff + 1; k < re.length - cutoff; k++) {
    re[k] = 0
    im[k] = 0
  }
  fft.inverse(re, im)
}

/** The product of two `n` x `n` matrices, stored row by row. */
function multiply(a: Float64Array, b: Float64Array, n: number): Float64Array {
  const c = new Float64Array(n * n)
  for (let blockI = 0; blockI < n; blockI += BLOCK) {
    for (let blockK = 0; blockK < n; blockK += BLOCK) {
      for (let blockJ = 0; blockJ < n; blockJ += BLOCK) {
        for (let i = blockI; i < blockI + BLOCK; i++) {
          for (let k = blockK; k < blockK + BLOCK; k++) {
            const factor = a[i * n + k]!
            for (let j = blockJ; j < blockJ + BLOCK; j++) c[i * n + j]! += factor * b[k * n + j]!
          }
        }
      }
    }
  }
  return c
}

function noise(rng: Rng, length: number): Float64Array {
  return Float64Array.from({ length }, () => rng.float() - 0.5)
}

const fft = new Fft(SIGNAL)

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  for (let n = 0; n < 3; n++) {
    const signal = noise(rng, SIGNAL)
    lowPass(fft, signal, 1 + rng.below(SIGNAL / 2 - 1))
    for (const x of signal) hash.addFloat(x)
  }
  const a = noise(rng, MATRIX * MATRIX)
  const b = noise(rng, MATRIX * MATRIX)
  for (const x of multiply(a, b, MATRIX)) hash.addFloat(x)
  return hash.value
})
