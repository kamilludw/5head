import { readFileSync } from 'node:fs'
import { parseExport } from './export.ts'
import { makeReport } from './report.ts'

const path = process.argv[2]
if (path === undefined) throw new Error('usage: cli-query <file>')
console.log(JSON.stringify(makeReport(parseExport(readFileSync(path, 'utf8'))), null, 2))
