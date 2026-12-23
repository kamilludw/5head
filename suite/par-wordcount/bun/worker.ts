import { nextMessage } from '../../lib/bun/worker.ts'

declare const self: Worker

/** The text between two cuts. */
export type Part = { from: number; to: number }

const shared = await nextMessage<SharedArrayBuffer>(self)

function countWords(text: string): Map<string, number> {
  const counts = new Map<string, number>()
  for (const word of text.match(/[a-z]+/g) ?? []) counts.set(word, (counts.get(word) ?? 0) + 1)
  return counts
}

self.onmessage = ({ data: { from, to } }: MessageEvent<Part>) => {
  const text = Buffer.from(shared, from, to - from).toString('latin1')
  self.postMessage(countWords(text.toLowerCase()))
}
self.postMessage('ready')
