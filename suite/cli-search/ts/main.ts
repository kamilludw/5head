import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { Search } from './search.ts'

/** Paths below `root`, with `/` between names, in no particular order. */
function listFiles(root: string, directory = ''): string[] {
  const files: string[] = []
  for (const entry of readdirSync(join(root, directory), { withFileTypes: true })) {
    if (entry.name.startsWith('.')) continue
    const path = directory === '' ? entry.name : `${directory}/${entry.name}`
    if (entry.isDirectory()) files.push(...listFiles(root, path))
    else if (entry.isFile()) files.push(path)
  }
  return files
}

const root = process.argv[2]
if (root === undefined) throw new Error('usage: cli-search <directory>')
const search = new Search()
for (const path of listFiles(root).sort()) search.addFile(path, readFileSync(join(root, path)))
console.log(search.report())
