import { validate } from '../ts/validate.ts'

const path = Bun.argv[2]
if (path === undefined) throw new Error('usage: cli-validate <file>')
await Bun.write(Bun.stdout, `${validate(await Bun.file(path).json()).join('\n')}\n`)
