/** The next message from a worker, or, inside one, from the main thread. */
export function nextMessage<T>(source: Worker): Promise<T> {
  return new Promise((resolve, reject) => {
    source.onmessage = ({ data }: MessageEvent<T>) => resolve(data)
    source.onerror = reject
  })
}
