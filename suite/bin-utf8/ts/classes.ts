import { REPLACEMENT } from './utf.ts'

export const CLASSES = 11

export function classOf(codePoint: number): number {
  if (codePoint === 0x20) return 0
  if (codePoint >= 0x30 && codePoint <= 0x39) return 1
  if (codePoint >= 0x41 && codePoint <= 0x5a) return 2
  if (codePoint >= 0x61 && codePoint <= 0x7a) return 3
  if (codePoint < 0x80) return 4
  if (codePoint < 0x100) return 5
  if (codePoint < 0x800) return 6
  if (codePoint === REPLACEMENT) return 7
  if (codePoint >= 0xe000 && codePoint <= 0xf8ff) return 8
  if (codePoint < 0x10000) return 9
  return 10
}
