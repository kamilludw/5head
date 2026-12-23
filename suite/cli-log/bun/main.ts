import { Summary, formatReport } from '../ts/summary.ts'

const path = Bun.argv[2]
if (path === undefined) throw new Error('usage: cli-log <file>')
const summary = new Summary()
const lines = (await Bun.file(path).text()).split('\n')
// The last line ends in a line break too.
if (lines.at(-1) === '') lines.pop()
for (const line of lines) summary.add(line)
await Bun.write(Bun.stdout, `${formatReport(summary)}\n`)
