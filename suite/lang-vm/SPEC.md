# lang-vm

A small language with 32-bit integers: syntax trees are compiled to bytecode, and a stack machine runs it. The machine is one loop around one big `switch` or `match`.

## Language

- A program is a list of functions; it starts with the first. A function has a name, parameters and a body of statements.
- Statements: `set name = value` (the first one in a function creates the variable), `store [index] = value`, `if` with two branches, `while`, `return`. Expressions: number, variable, `load [index]`, `not`, a call, and a binary operation, whose node names the instruction that does it.
- Arithmetic wraps to 32 bits. Dividing by 0 gives 0, and so does the remainder; `-2^31 / -1` wraps to `-2^31`. Shifts take the low five bits of the right side; `shr` keeps the sign. `less`, `equal` and `not` (is it 0?) give 1 or 0. Memory has 1,024 words, zero at the start of a run; an index takes its low ten bits.

## Bytecode

A flat array of 32-bit words, an opcode followed by its operands. In this order from 0: `push n`, `get slot`, `set slot`, `load`, `store`, `add`, `sub`, `mul`, `div`, `rem`, `and`, `or`, `xor`, `shl`, `shr`, `less`, `equal`, `not`, `jump address`, `jump-if-zero address`, `call address count`, `enter count`, `return`.

- Operands are compiled left before right, an index before its value. Nothing is folded or left out.
- A function is `enter` (how many variables it has besides the parameters), its body, `push 0`, `return`. Slots count from 0: parameters, then variables in the order in which the source sets them first. Functions follow each other; the addresses of calls are filled in at the end.
- `if`: condition, `jump-if-zero` to the second branch, first branch, `jump` to the end, second branch; without a second branch there is no `jump`. `while`: condition, `jump-if-zero` to the end, body, `jump` to the condition.
- `call` saves the program counter and the frame on a second stack; the arguments become the first slots of the new frame. `enter` pushes zeros. `return` replaces the frame with the result, and ends the run when no call is open.

## Work

- One iteration draws from `Rng(i)`, compiles and runs 22 programs, one after the other:
  1. `primes(1000 + below(25), 50)`: how many primes there are below `limit`, `limit - 1` and so on, 50 limits added up, each with a new sieve in memory;
  2. `fib(20 + below(3))`, recursive;
  3. 20 generated programs, each with one argument, `below(1,000,000)`, drawn after the program.
- A generated program has three functions. `main(seed)` sets `a`, `b`, `c` and `d` to expressions of depth 1 over `seed` and the ones before, then runs `4 + below(4)` statements 1,500 times, counting with `n`, and returns `a ^ b ^ c ^ d ^ load[a]`. `first(x, y)` and `second(x, y)`: `if` an expression of depth 2 `return` one of depth 3, then `return` another of depth 3. They're drawn in the order `first`, `second`, `main`, and `main` comes first in the program. Only `main` contains calls, and it knows `a` to `d` and the counters of the loops around.
- Expression of depth `d`: if `d` is 0 or `below(4)` is 0, a leaf: `below(3)` is 0: number `below(2000) - 1000`; otherwise variable `below(count)`. Otherwise `below(12)`: 0 `load`, 1 `not`, 2 a call (`below(2)`: `first` or `second`) in `main` and a binary operation in the others, 3 and more a binary operation, instruction `add + below(12)`; the parts have depth `d - 1`.
- Statement at nesting `k` (0 for the body of the main loop), `below(8)`: 0 `store` with index and value of depth 2; 1 or 2 `if` with a condition of depth 2, `1 + below(3)` statements at `k + 1`, `below(3)` in the other branch; 3 a loop with its own counter `i` or `j`: `set` it to 0, while it is below `2 + below(5)` do `1 + below(3)` statements at `k + 1`, add 1; otherwise `set` one of `a` to `d` (`below(4)`) to an expression of depth 3. At `k = 2` there are only the last kind and `store`: a draw of 1 to 3 means `set`.
- Hash, per program: every word of the bytecode, its length, the result and the number of instructions executed.
