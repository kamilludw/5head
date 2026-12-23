mod compiler;
mod language;
mod programs;

use lib::{Hash, Rng, run};

use compiler::compile;
use language::*;
use programs::{draw_program, fib, primes};

const GENERATED: usize = 20;
const MEMORY_WORDS: usize = 1024;
const STACK_WORDS: usize = 4096;
const FRAME_WORDS: usize = 1024;

struct Outcome {
    result: i32,
    steps: u32,
}

fn address(word: i32) -> usize {
    word as usize & (MEMORY_WORDS - 1)
}

fn execute(code: &[i32], args: &[i32]) -> Outcome {
    let mut memory = vec![0; MEMORY_WORDS];
    let mut stack = vec![0; STACK_WORDS];
    // Program counter and frame of every open call.
    let mut frames = vec![0; FRAME_WORDS];
    stack[..args.len()].copy_from_slice(args);
    let mut top = args.len();
    let mut frame = 0;
    let mut depth = 0;
    let mut pc = 0;
    let mut steps = 0;
    loop {
        steps += 1;
        let opcode = code[pc];
        pc += 1;
        match opcode {
            PUSH => {
                stack[top] = code[pc];
                top += 1;
                pc += 1;
            }
            GET => {
                stack[top] = stack[frame + code[pc] as usize];
                top += 1;
                pc += 1;
            }
            SET => {
                top -= 1;
                stack[frame + code[pc] as usize] = stack[top];
                pc += 1;
            }
            LOAD => stack[top - 1] = memory[address(stack[top - 1])],
            STORE => {
                top -= 2;
                memory[address(stack[top])] = stack[top + 1];
            }
            ADD => {
                top -= 1;
                stack[top - 1] = stack[top - 1].wrapping_add(stack[top]);
            }
            SUB => {
                top -= 1;
                stack[top - 1] = stack[top - 1].wrapping_sub(stack[top]);
            }
            MUL => {
                top -= 1;
                stack[top - 1] = stack[top - 1].wrapping_mul(stack[top]);
            }
            DIV => {
                top -= 1;
                stack[top - 1] = if stack[top] == 0 { 0 } else { stack[top - 1].wrapping_div(stack[top]) };
            }
            REM => {
                top -= 1;
                stack[top - 1] = if stack[top] == 0 { 0 } else { stack[top - 1].wrapping_rem(stack[top]) };
            }
            AND => {
                top -= 1;
                stack[top - 1] &= stack[top];
            }
            OR => {
                top -= 1;
                stack[top - 1] |= stack[top];
            }
            XOR => {
                top -= 1;
                stack[top - 1] ^= stack[top];
            }
            SHL => {
                top -= 1;
                stack[top - 1] = stack[top - 1].wrapping_shl(stack[top] as u32);
            }
            SHR => {
                top -= 1;
                stack[top - 1] = stack[top - 1].wrapping_shr(stack[top] as u32);
            }
            LESS => {
                top -= 1;
                stack[top - 1] = i32::from(stack[top - 1] < stack[top]);
            }
            EQUAL => {
                top -= 1;
                stack[top - 1] = i32::from(stack[top - 1] == stack[top]);
            }
            NOT => stack[top - 1] = i32::from(stack[top - 1] == 0),
            JUMP => pc = code[pc] as usize,
            JUMP_IF_ZERO => {
                top -= 1;
                pc = if stack[top] == 0 { code[pc] as usize } else { pc + 1 };
            }
            CALL => {
                frames[depth] = pc + 2;
                frames[depth + 1] = frame;
                depth += 2;
                frame = top - code[pc + 1] as usize;
                pc = code[pc] as usize;
            }
            ENTER => {
                for _ in 0..code[pc] {
                    stack[top] = 0;
                    top += 1;
                }
                pc += 1;
            }
            RETURN => {
                let result = stack[top - 1];
                if depth == 0 {
                    return Outcome { result, steps };
                }
                stack[frame] = result;
                top = frame + 1;
                depth -= 2;
                pc = frames[depth];
                frame = frames[depth + 1];
            }
            _ => panic!("bad opcode {opcode} at {}", pc - 1),
        }
    }
}

fn main() {
    let (primes, fib) = (primes(), fib());

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        let mut compile_and_run = |program: &[FunctionNode], args: &[u32]| {
            let args: Vec<i32> = args.iter().map(|&arg| arg as i32).collect();
            let code = compile(program);
            let Outcome { result, steps } = execute(&code, &args);
            for &word in &code {
                hash.add(word as u32);
            }
            for n in [code.len() as u32, result as u32, steps] {
                hash.add(n);
            }
        };
        compile_and_run(&primes, &[1000 + rng.below(25), 50]);
        compile_and_run(&fib, &[20 + rng.below(3)]);
        for _ in 0..GENERATED {
            let program = draw_program(&mut rng);
            compile_and_run(&program, &[rng.below(1_000_000)]);
        }
        hash.value()
    });
}
