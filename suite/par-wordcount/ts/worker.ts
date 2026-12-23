import { parentPort, workerData } from 'node:worker_threads'

/** The text between two cuts. */
export type Part = { from: number; to: number }

const port = parentPort!
const shared = workerData as SharedArrayBuffer

function countWords(text: string): Map<string, number> {
  const counts = new Map<string, number>()
  for (const word of text.match(/[a-z]+/g) ?? []) counts.set(word, (counts.get(word) ?? 0) + 1)
  return counts
}

port.on('message', ({ from, to }: Part) => {
  const text = Buffer.from(shared, from, to - from).toString('latin1')
  port.postMessage(countWords(text.toLowerCase()))
})
