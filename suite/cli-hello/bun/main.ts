import { argv, stdout, write } from 'bun'

const who = argv[2]
if (who === undefined) throw new Error('usage: cli-hello <name>')
await write(stdout, `hello ${who}\n`)
