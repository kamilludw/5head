export const SCREENS = 20_000
export const HISTORY_DAYS = 168
export const WINDOW_DAYS = 112
export const FORECAST_DAYS = 14

/** What a worker shares with the main thread, and which screens are its own. */
export type Share = {
  /** `HISTORY_DAYS` values per screen. */
  history: Int32Array
  /** `FORECAST_DAYS` values per screen. */
  forecasts: Int32Array
  /** The index of the smoothing pair that won, per screen. */
  winners: Int32Array
  firstScreen: number
  /** Exclusive. */
  endScreen: number
}

/** Asks a worker to forecast its screens; it answers with the same message when it is done. */
export type Job = { startDay: number }
