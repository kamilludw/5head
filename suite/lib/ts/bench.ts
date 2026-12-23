/** Times `iteration` for as many rounds as the first argument says and prints the result as one JSON line. */
export function run(iteration: (i: number) => number): void {
  const rounds = Number(process.argv[2] ?? 10)
  const iterationsMs: number[] = []
  const checksum = new Hash()
  for (let i = 0; i < rounds; i++) {
    const start = performance.now()
    const result = iteration(i)
    iterationsMs.push(performance.now() - start)
    checksum.add(result)
  }
  printResult(checksum.value, iterationsMs)
}

export function printResult(checksum: number, iterationsMs: number[]): void {
  console.log(JSON.stringify({ checksum: checksum.toString(16).padStart(8, '0'), iterationsMs }))
}

/** xorshift32 */
export class Rng {
  private state: number

  constructor(seed: number) {
    // Spread small seeds, and avoid the one state xorshift never leaves.
    this.state = Math.imul(seed + 1, 0x9e3779b1) | 0 || 1
  }

  /** A uint32. */
  next(): number {
    let s = this.state
    s ^= s << 13
    s ^= s >>> 17
    s ^= s << 5
    this.state = s
    return s >>> 0
  }

  /** An integer in [0, n). */
  below(n: number): number {
    return this.next() % n
  }

  /** A double in [0, 1). */
  float(): number {
    return this.next() / 4294967296
  }
}

const floatBits = new DataView(new ArrayBuffer(8))

/** FNV-1a over 32-bit words. */
export class Hash {
  private state = 0x811c9dc5 | 0

  get value(): number {
    return this.state >>> 0
  }

  /** Any integer; only its low 32 bits count. */
  add(n: number): void {
    this.state = Math.imul(this.state ^ n, 0x01000193)
  }

  /** The exact bits. */
  addFloat(x: number): void {
    floatBits.setFloat64(0, x)
    this.add(floatBits.getInt32(0))
    this.add(floatBits.getInt32(4))
  }

  /** The length in code points, then every code point. */
  addString(s: string): void {
    let length = 0
    for (const char of s) {
      this.add(char.codePointAt(0)!)
      length++
    }
    this.add(length)
  }

  /** Every byte, then their number. */
  addBytes(bytes: Uint8Array): void {
    for (const byte of bytes) this.add(byte)
    this.add(bytes.length)
  }
}
