package main

import (
	"log"

	lib "fivehead/lib/go"
)

const (
	generated   = 20
	memoryWords = 1024
	stackWords  = 4096
	frameWords  = 1024
)

func toInt(condition bool) int32 {
	if condition {
		return 1
	}
	return 0
}

func execute(code, args []int32) (result int32, steps int) {
	memory := make([]int32, memoryWords)
	stack := make([]int32, stackWords)
	// frames holds the program counter and the frame of every open call.
	frames := make([]int32, frameWords)
	top := int32(copy(stack, args))
	frame := int32(0)
	depth := 0
	pc := int32(0)
	for {
		steps++
		opcode := code[pc]
		pc++
		switch opcode {
		case push:
			stack[top] = code[pc]
			top++
			pc++
		case get:
			stack[top] = stack[frame+code[pc]]
			top++
			pc++
		case set:
			top--
			stack[frame+code[pc]] = stack[top]
			pc++
		case load:
			stack[top-1] = memory[stack[top-1]&(memoryWords-1)]
		case store:
			top -= 2
			memory[stack[top]&(memoryWords-1)] = stack[top+1]
		case add:
			top--
			stack[top-1] += stack[top]
		case sub:
			top--
			stack[top-1] -= stack[top]
		case mul:
			top--
			stack[top-1] *= stack[top]
		case div:
			top--
			if stack[top] == 0 {
				stack[top-1] = 0
			} else {
				stack[top-1] /= stack[top]
			}
		case rem:
			top--
			if stack[top] == 0 {
				stack[top-1] = 0
			} else {
				stack[top-1] %= stack[top]
			}
		case and:
			top--
			stack[top-1] &= stack[top]
		case or:
			top--
			stack[top-1] |= stack[top]
		case xor:
			top--
			stack[top-1] ^= stack[top]
		case shl:
			top--
			stack[top-1] <<= stack[top] & 31
		case shr:
			top--
			stack[top-1] >>= stack[top] & 31
		case less:
			top--
			stack[top-1] = toInt(stack[top-1] < stack[top])
		case equal:
			top--
			stack[top-1] = toInt(stack[top-1] == stack[top])
		case not:
			stack[top-1] = toInt(stack[top-1] == 0)
		case jump:
			pc = code[pc]
		case jumpIfZero:
			top--
			if stack[top] == 0 {
				pc = code[pc]
			} else {
				pc++
			}
		case call:
			frames[depth] = pc + 2
			frames[depth+1] = frame
			depth += 2
			frame = top - code[pc+1]
			pc = code[pc]
		case enter:
			for range code[pc] {
				stack[top] = 0
				top++
			}
			pc++
		case ret:
			result = stack[top-1]
			if depth == 0 {
				return result, steps
			}
			stack[frame] = result
			top = frame + 1
			depth -= 2
			pc = frames[depth]
			frame = frames[depth+1]
		default:
			log.Fatalf("bad opcode %d at %d", opcode, pc-1)
		}
	}
}

func main() {
	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		compileAndRun := func(program []functionNode, args ...int) {
			words := make([]int32, len(args))
			for n, arg := range args {
				words[n] = int32(arg)
			}
			code := compile(program)
			result, steps := execute(code, words)
			for _, word := range code {
				hash.AddInt(int(word))
			}
			for _, n := range []int{len(code), int(result), steps} {
				hash.AddInt(n)
			}
		}
		compileAndRun(primesProgram, 1000+rng.Below(25), 50)
		compileAndRun(fibProgram, 20+rng.Below(3))
		for range generated {
			program := drawProgram(rng)
			compileAndRun(program, rng.Below(1_000_000))
		}
		return hash.Value()
	})
}
