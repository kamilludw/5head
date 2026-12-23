import { Hash, Rng, run } from '../../lib/ts/bench.ts'

const LARGE_DEPTH = 22
/** About the same number of nodes for each depth. */
const BATCHES = [
  { depth: 4, trees: 16_000 },
  { depth: 8, trees: 1240 },
  { depth: 12, trees: 100 },
  { depth: 16, trees: 8 },
]
const DESCENTS = 20
const DESCENT_STEPS = 8

class TreeNode {
  readonly value: number
  readonly left: TreeNode | null
  readonly right: TreeNode | null

  constructor(value: number, left: TreeNode | null, right: TreeNode | null) {
    this.value = value
    this.left = left
    this.right = right
  }
}

function grow(rng: Rng, depth: number): TreeNode {
  const value = rng.below(1_000_000)
  const left = growChild(rng, depth)
  const right = growChild(rng, depth)
  return new TreeNode(value, left, right)
}

function growChild(rng: Rng, parentDepth: number): TreeNode | null {
  if (parentDepth === 0 || rng.below(16) === 0) return null
  return grow(rng, parentDepth - 1)
}

function count(tree: TreeNode | null): number {
  return tree === null ? 0 : 1 + count(tree.left) + count(tree.right)
}

/** An int32 that depends on every value and on the shape. */
function mix(tree: TreeNode | null): number {
  if (tree === null) return 1
  return (tree.value + Math.imul(31, mix(tree.left)) + Math.imul(17, mix(tree.right))) | 0
}

function descend(rng: Rng, root: TreeNode): TreeNode {
  let node = root
  for (let step = 0; step < DESCENT_STEPS; step++) {
    const child = rng.below(2) === 0 ? node.left : node.right
    if (child === null) break
    node = child
  }
  return node
}

const large = grow(new Rng(1), LARGE_DEPTH)

run((i) => {
  const rng = new Rng(i + 10)
  const hash = new Hash()
  for (const { depth, trees } of BATCHES) {
    for (let n = 0; n < trees; n++) {
      const tree = grow(rng, depth)
      hash.add(count(tree))
      hash.add(mix(tree))
    }
  }
  for (let n = 0; n < DESCENTS; n++) hash.add(mix(descend(rng, large)))
  return hash.value
})
