import { readFileSync } from 'node:fs'
import { validate } from './validate.ts'

const path = process.argv[2]
if (path === undefined) throw new Error('usage: cli-validate <file>')
console.log(validate(JSON.parse(readFileSync(path, 'utf8'))).join('\n'))
