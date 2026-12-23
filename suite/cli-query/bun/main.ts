import { parseExport } from '../ts/export.ts'
import { makeReport } from '../ts/report.ts'

const path = Bun.argv[2]
if (path === undefined) throw new Error('usage: cli-query <file>')
await Bun.write(Bun.stdout, `${JSON.stringify(makeReport(parseExport(await Bun.file(path).text())), null, 2)}\n`)
