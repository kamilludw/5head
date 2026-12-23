export const VARINT = 0
export const FIXED64 = 1
export const BYTES = 2
export const FIXED32 = 5

export const MAX_VARINT_SIZE = 8

export const Fault = { truncated: 1, varint: 2, tag: 3, text: 4, double: 5 } as const
export type Fault = keyof typeof Fault

export class DecodeError extends Error {
  readonly fault: Fault

  constructor(fault: Fault) {
    super(`cannot decode: ${fault}`)
    this.fault = fault
  }
}
