import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const DEGREE = 16
const MIN_KEYS = DEGREE - 1
const MAX_KEYS = 2 * DEGREE - 1

const KEYS = 150_000
const LOADS = 90_000
const CHURNS = 150_000
const SCANS = 750
const SCAN_WIDTH = 2000

type Visit = (key: number, value: number) => void
type Entry = { key: number; value: number }

/** The index of the first key that is not below `key`. */
function lowerBound(keys: number[], key: number): number {
  let low = 0
  let high = keys.length
  while (low < high) {
    const middle = (low + high) >> 1
    if (keys[middle]! < key) low = middle + 1
    else high = middle
  }
  return low
}

/** children[k] holds what lies between keys[k - 1] and keys[k]; a leaf has none. */
class Node {
  keys: number[] = []
  values: number[] = []
  children: Node[] = []

  get isLeaf(): boolean {
    return this.children.length === 0
  }

  get(key: number): number | undefined {
    const at = lowerBound(this.keys, key)
    if (this.keys[at] === key) return this.values[at]
    return this.isLeaf ? undefined : this.children[at]!.get(key)
  }

  /** Returns the value replaced. May leave this node with one key too many. */
  insert(key: number, value: number): number | undefined {
    const at = lowerBound(this.keys, key)
    if (this.keys[at] === key) {
      const replaced = this.values[at]
      this.values[at] = value
      return replaced
    }
    if (this.isLeaf) {
      this.keys.splice(at, 0, key)
      this.values.splice(at, 0, value)
      return undefined
    }
    const replaced = this.children[at]!.insert(key, value)
    this.splitIfOverfull(at)
    return replaced
  }

  splitIfOverfull(at: number): void {
    const child = this.children[at]!
    if (child.keys.length <= MAX_KEYS) return
    const right = new Node()
    right.keys = child.keys.splice(DEGREE + 1)
    right.values = child.values.splice(DEGREE + 1)
    right.children = child.children.splice(DEGREE + 1)
    this.keys.splice(at, 0, child.keys.pop()!)
    this.values.splice(at, 0, child.values.pop()!)
    this.children.splice(at + 1, 0, right)
  }

  /** Returns the value removed. May leave this node with one key too few. */
  remove(key: number): number | undefined {
    const at = lowerBound(this.keys, key)
    const isHere = this.keys[at] === key
    if (this.isLeaf) {
      if (!isHere) return undefined
      this.keys.splice(at, 1)
      return this.values.splice(at, 1)[0]
    }
    let removed: number | undefined
    if (isHere) {
      removed = this.values[at]
      const before = this.children[at]!.removeLast()
      this.keys[at] = before.key
      this.values[at] = before.value
    } else {
      removed = this.children[at]!.remove(key)
    }
    this.topUp(at)
    return removed
  }

  private removeLast(): Entry {
    if (this.isLeaf) return { key: this.keys.pop()!, value: this.values.pop()! }
    const at = this.children.length - 1
    const last = this.children[at]!.removeLast()
    this.topUp(at)
    return last
  }

  /** Gives the child at `at` a key from a sibling, or merges the two, if it has too few. */
  private topUp(at: number): void {
    if (this.children[at]!.keys.length >= MIN_KEYS) return
    if (at > 0 && this.children[at - 1]!.keys.length > MIN_KEYS) this.moveRight(at - 1)
    else if (at < this.keys.length && this.children[at + 1]!.keys.length > MIN_KEYS) this.moveLeft(at)
    else this.mergeAround(at > 0 ? at - 1 : at)
  }

  /** The last entry of the child left of key `at` goes up, and that key down to the right. */
  private moveRight(at: number): void {
    const left = this.children[at]!
    const right = this.children[at + 1]!
    right.keys.unshift(this.keys[at]!)
    right.values.unshift(this.values[at]!)
    this.keys[at] = left.keys.pop()!
    this.values[at] = left.values.pop()!
    if (!left.isLeaf) right.children.unshift(left.children.pop()!)
  }

  /** The first entry of the child right of key `at` goes up, and that key down to the left. */
  private moveLeft(at: number): void {
    const left = this.children[at]!
    const right = this.children[at + 1]!
    left.keys.push(this.keys[at]!)
    left.values.push(this.values[at]!)
    this.keys[at] = right.keys.shift()!
    this.values[at] = right.values.shift()!
    if (!right.isLeaf) left.children.push(right.children.shift()!)
  }

  private mergeAround(at: number): void {
    const left = this.children[at]!
    const right = this.children.splice(at + 1, 1)[0]!
    left.keys.push(...this.keys.splice(at, 1), ...right.keys)
    left.values.push(...this.values.splice(at, 1), ...right.values)
    left.children.push(...right.children)
  }

  scan(from: number, to: number, visit: Visit): void {
    for (let at = lowerBound(this.keys, from); ; at++) {
      if (!this.isLeaf) this.children[at]!.scan(from, to, visit)
      if (at === this.keys.length || this.keys[at]! >= to) return
      visit(this.keys[at]!, this.values[at]!)
    }
  }

  height(): number {
    return this.isLeaf ? 1 : 1 + this.children[0]!.height()
  }

  countNodes(): number {
    return this.children.reduce((sum, child) => sum + child.countNodes(), 1)
  }
}

class BTree {
  root = new Node()

  get(key: number): number | undefined {
    return this.root.get(key)
  }

  /** Returns the value replaced. */
  insert(key: number, value: number): number | undefined {
    const replaced = this.root.insert(key, value)
    if (this.root.keys.length > MAX_KEYS) {
      const root = new Node()
      root.children.push(this.root)
      root.splitIfOverfull(0)
      this.root = root
    }
    return replaced
  }

  /** Returns the value removed. */
  remove(key: number): number | undefined {
    const removed = this.root.remove(key)
    if (this.root.keys.length === 0 && !this.root.isLeaf) this.root = this.root.children[0]!
    return removed
  }

  /** Visits the entries with from <= key < to in ascending order. */
  scan(from: number, to: number, visit: Visit): void {
    this.root.scan(from, to, visit)
  }
}

run((i) => {
  const rng = new Rng(i)
  const hash = new Hash()
  const tree = new BTree()
  let inserts = 0
  const add = (value: number | undefined) => hash.add(value ?? -1)

  for (; inserts < LOADS; inserts++) add(tree.insert(rng.below(KEYS), inserts))

  for (let n = 0; n < CHURNS; n++) {
    const kind = rng.below(4)
    const key = rng.below(KEYS)
    if (kind === 0) add(tree.insert(key, inserts++))
    else if (kind === 1) add(tree.get(key))
    else add(tree.remove(key))
  }

  for (let n = 0; n < SCANS; n++) {
    const from = rng.below(KEYS)
    let count = 0
    let total = 0
    tree.scan(from, from + 1 + rng.below(SCAN_WIDTH), (_, value) => {
      count++
      total += value
    })
    hash.add(count)
    hash.add(total)
  }

  const keys: number[] = []
  tree.scan(0, KEYS, (key) => keys.push(key))
  for (let n = 1; n < keys.length; n += 2) add(tree.remove(keys[n]!))

  hash.add(tree.root.height())
  hash.add(tree.root.countNodes())
  tree.scan(0, KEYS, (key, value) => {
    hash.add(key)
    hash.add(value)
  })
  return hash.value
})
