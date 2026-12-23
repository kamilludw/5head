import { readFileSync } from 'node:fs'
import { Summary, formatReport } from './summary.ts'

const path = process.argv[2]
if (path === undefined) throw new Error('usage: cli-log <file>')
const summary = new Summary()
const lines = readFileSync(path, 'utf8').split('\n')
// The last line ends in a line break too.
if (lines.at(-1) === '') lines.pop()
for (const line of lines) summary.add(line)
console.log(formatReport(summary))
