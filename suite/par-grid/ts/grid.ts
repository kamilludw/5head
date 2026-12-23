export const WIDTH = 1_280
export const HEIGHT = 1_024
export const STEPS = 40
export const THREADS = 4

/** A rectangle that starts out hotter than the rest. */
export type Plate = { left: number; top: number; width: number; height: number; temperature: number }

/** What a worker shares with the main thread and the others, and which rows are its own. */
export type Share = {
  /** The first holds the start; each step reads one and writes the other. */
  grids: [Float64Array, Float64Array]
  conductivity: Float64Array
  rowSums: Float64Array
  barrier: Int32Array
  firstRow: number
  /** Exclusive. */
  endRow: number
}

/** Asks a worker for one iteration on its rows; it answers with `done` when all steps are taken. */
export type Job = { plates: Plate[] }
export const DONE = 'done'
