import { Search } from '../ts/search.ts'

const root = Bun.argv[2]
if (root === undefined) throw new Error('usage: cli-search <directory>')
const search = new Search()
// A glob passes over names that start with a dot, as the SPEC asks.
const paths = [...new Bun.Glob('**').scanSync(root)].sort()
for (const path of paths) search.addFile(path, Buffer.from(await Bun.file(`${root}/${path}`).arrayBuffer()))
await Bun.write(Bun.stdout, `${search.report()}\n`)
