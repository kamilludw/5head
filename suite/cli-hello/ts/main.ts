const who = process.argv[2]
if (who === undefined) throw new Error('usage: cli-hello <name>')
console.log(`hello ${who}`)
