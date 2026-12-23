/** What a state is made of. */
type Value = string | number | boolean | List | Fields
type List = Value[]
type Fields = { [name: string]: Value }
type Path = (string | number)[]
export type Patch = { op: 'replace' | 'add'; path: Path; value: Value } | { op: 'remove'; path: Path }

function isFields(value: Value): value is Fields {
  return typeof value === 'object' && !Array.isArray(value)
}

function compare(before: Value, after: Value, path: Path, patches: Patch[]): void {
  if (Array.isArray(before) && Array.isArray(after)) {
    for (const [n, value] of after.entries()) {
      const old = before[n]
      if (old === undefined) patches.push({ op: 'add', path: [...path, n], value })
      else if (old !== value) compare(old, value, [...path, n], patches)
    }
    // From the end, so that no item moves before its turn.
    for (let n = before.length - 1; n >= after.length; n--) patches.push({ op: 'remove', path: [...path, n] })
    return
  }
  // An object with another id is another thing.
  if (!isFields(before) || !isFields(after) || before.id !== after.id) {
    patches.push({ op: 'replace', path, value: after })
    return
  }
  for (const [name, value] of Object.entries(after)) {
    const old = before[name]
    if (old === undefined) patches.push({ op: 'add', path: [...path, name], value })
    else if (old !== value) compare(old, value, [...path, name], patches)
  }
  for (const name of Object.keys(before)) {
    if (after[name] === undefined) patches.push({ op: 'remove', path: [...path, name] })
  }
}

/** What turns one state into another. Only parts that the two do not share are looked at. */
export function diff(before: Value, after: Value): Patch[] {
  const patches: Patch[] = []
  if (before !== after) compare(before, after, [], patches)
  return patches
}

/** The state with the patches applied. It shares with the old one whatever they leave alone. */
export function applyPatches<T extends Fields>(state: T, patches: Patch[]): T {
  // Made here, so they may be changed. All else belongs to other states too.
  const copies = new Set<List | Fields>()
  const copyOnce = (value: Value | undefined): List | Fields => {
    if (typeof value !== 'object') throw new Error('a patch has a path that leads nowhere')
    if (copies.has(value)) return value
    const copy = Array.isArray(value) ? [...value] : { ...value }
    copies.add(copy)
    return copy
  }

  const root = copyOnce(state)
  for (const patch of patches) {
    let parent = root
    for (const key of patch.path.slice(0, -1)) {
      const child = copyOnce(Array.isArray(parent) ? parent[Number(key)] : parent[key])
      if (Array.isArray(parent)) parent[Number(key)] = child
      else parent[key] = child
      parent = child
    }
    const key = patch.path.at(-1)!
    if (Array.isArray(parent)) {
      if (patch.op === 'replace') parent[Number(key)] = patch.value
      else if (patch.op === 'add') parent.splice(Number(key), 0, patch.value)
      else parent.splice(Number(key), 1)
    } else if (patch.op === 'remove') {
      delete parent[key]
    } else {
      parent[key] = patch.value
    }
  }
  return root as T
}
