// Plain series, so that every language returns the same bits. Good to about 1e-14.

const PI = 3.141592653589793
const LN2 = 0.6931471805599453

export function sin(x: number): number {
  let r = x - 2 * PI * Math.floor(x / (2 * PI) + 0.5)
  if (r > PI / 2) r = PI - r
  else if (r < -PI / 2) r = -PI - r
  const r2 = r * r
  let sum = 1
  for (let n = 20; n >= 2; n -= 2) sum = 1 - (r2 / (n * (n + 1))) * sum
  return r * sum
}

export function cos(x: number): number {
  return sin(x + PI / 2)
}

export function exp(x: number): number {
  const k = Math.floor(x / LN2 + 0.5)
  const r = x - k * LN2
  let sum = 1
  for (let n = 14; n >= 1; n--) sum = 1 + (r / n) * sum
  for (let i = 0; i < k; i++) sum *= 2
  for (let i = 0; i > k; i--) sum /= 2
  return sum
}

/** For x > 0. */
export function ln(x: number): number {
  let k = 0
  let m = x
  while (m > 1.5) {
    m /= 2
    k++
  }
  while (m < 0.75) {
    m *= 2
    k--
  }
  const z = (m - 1) / (m + 1)
  const z2 = z * z
  let sum = 0
  for (let n = 25; n >= 1; n -= 2) sum = 1 / n + z2 * sum
  return 2 * z * sum + k * LN2
}
