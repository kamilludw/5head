# cli-hello

Prints one line and exits. There is no work in it, so what is left is the time to start and stop a process.

- `cli-hello <name>` prints `hello <name>` and a line break.
- Without an argument it prints how to call it to standard error and fails.

## Bun's own library

`Bun.argv` and `Bun.write` to `Bun.stdout` in place of `process.argv` and `console.log`.
