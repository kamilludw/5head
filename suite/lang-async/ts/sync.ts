type Node<T> = { value: T; next: Node<T> | undefined }

/** An unbounded first-in, first-out list. */
class Fifo<T> {
  private first: Node<T> | undefined
  private last: Node<T> | undefined
  size = 0

  push(value: T): void {
    const node: Node<T> = { value, next: undefined }
    if (this.last === undefined) this.first = node
    else this.last.next = node
    this.last = node
    this.size++
  }

  shift(): T | undefined {
    const node = this.first
    if (node === undefined) return undefined
    this.first = node.next
    if (this.first === undefined) this.last = undefined
    this.size--
    return node.value
  }
}

export class Semaphore {
  private free: number
  private readonly waiting = new Fifo<() => void>()

  constructor(permits: number) {
    this.free = permits
  }

  async acquire(): Promise<void> {
    if (this.free > 0) {
      this.free--
      return
    }
    await new Promise<void>((resolve) => this.waiting.push(resolve))
  }

  /** Hands the permit to whoever waits longest. */
  release(): void {
    const next = this.waiting.shift()
    if (next === undefined) this.free++
    else next()
  }
}

export class BoundedQueue<T extends object> {
  private readonly capacity: number
  private readonly items = new Fifo<T>()
  private readonly senders = new Fifo<{ item: T; resume: () => void }>()
  private readonly receivers = new Fifo<(item: T | undefined) => void>()
  private closed = false

  constructor(capacity: number) {
    this.capacity = capacity
  }

  /** Waits while the queue is full. */
  async send(item: T): Promise<void> {
    if (this.closed) throw new Error('the queue is closed')
    const receiver = this.receivers.shift()
    if (receiver !== undefined) {
      receiver(item)
    } else if (this.items.size < this.capacity) {
      this.items.push(item)
    } else {
      await new Promise<void>((resume) => this.senders.push({ item, resume }))
    }
  }

  /** Waits while the queue is empty; undefined once it is closed as well. */
  async receive(): Promise<T | undefined> {
    const item = this.items.shift()
    if (item === undefined) {
      if (this.closed) return undefined
      return new Promise((resolve) => this.receivers.push(resolve))
    }
    const sender = this.senders.shift()
    if (sender !== undefined) {
      this.items.push(sender.item)
      sender.resume()
    }
    return item
  }

  /** Only when no sender waits any more. */
  close(): void {
    this.closed = true
    for (let receiver = this.receivers.shift(); receiver !== undefined; receiver = this.receivers.shift()) {
      receiver(undefined)
    }
  }
}
