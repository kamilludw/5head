import type { MessagePort } from 'node:worker_threads'

/** The sending end of a bounded queue. It holds a credit for every free place. */
export class Sender<T> {
  private readonly port: MessagePort
  private credits: number
  private wake = () => {}

  constructor(port: MessagePort, credits: number) {
    this.port = port
    this.credits = credits
    port.on('message', () => {
      this.credits++
      this.wake()
    })
  }

  async send(item: T): Promise<void> {
    while (this.credits === 0) {
      await new Promise<void>((resolve) => {
        this.wake = resolve
      })
    }
    this.credits--
    this.port.postMessage(item)
  }
}

/** The receiving end of one or more queues. It returns a credit for every item it takes. */
export class Receiver<T> {
  private readonly waiting: { item: T; from: MessagePort }[] = []
  private wake = () => {}

  constructor(ports: MessagePort[]) {
    for (const from of ports) {
      from.on('message', (item: T) => {
        this.waiting.push({ item, from })
        this.wake()
      })
    }
  }

  async receive(): Promise<T> {
    while (this.waiting.length === 0) {
      await new Promise<void>((resolve) => {
        this.wake = resolve
      })
    }
    const { item, from } = this.waiting.shift()!
    from.postMessage('credit')
    return item
  }
}
