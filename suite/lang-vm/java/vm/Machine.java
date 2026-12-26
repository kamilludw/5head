package vm;

public final class Machine {
    private static final int MEMORY_WORDS = 1024;
    private static final int STACK_WORDS = 4096;
    private static final int FRAME_WORDS = 1024;

    private Machine() {}

    public record Outcome(int result, int steps) {}

    public static Outcome execute(int[] code, int[] args) {
        var memory = new int[MEMORY_WORDS];
        var stack = new int[STACK_WORDS];
        // Program counter and frame of every open call.
        var frames = new int[FRAME_WORDS];
        System.arraycopy(args, 0, stack, 0, args.length);
        int top = args.length;
        int frame = 0;
        int depth = 0;
        int pc = 0;
        int steps = 0;
        while (true) {
            steps++;
            int opcode = code[pc++];
            switch (opcode) {
                case Op.PUSH -> stack[top++] = code[pc++];
                case Op.GET -> stack[top++] = stack[frame + code[pc++]];
                case Op.SET -> stack[frame + code[pc++]] = stack[--top];
                case Op.LOAD -> stack[top - 1] = memory[stack[top - 1] & (MEMORY_WORDS - 1)];
                case Op.STORE -> {
                    top -= 2;
                    memory[stack[top] & (MEMORY_WORDS - 1)] = stack[top + 1];
                }
                case Op.ADD -> {
                    top--;
                    stack[top - 1] += stack[top];
                }
                case Op.SUB -> {
                    top--;
                    stack[top - 1] -= stack[top];
                }
                case Op.MUL -> {
                    top--;
                    stack[top - 1] *= stack[top];
                }
                case Op.DIV -> {
                    top--;
                    stack[top - 1] = stack[top] == 0 ? 0 : stack[top - 1] / stack[top];
                }
                case Op.REM -> {
                    top--;
                    stack[top - 1] = stack[top] == 0 ? 0 : stack[top - 1] % stack[top];
                }
                case Op.AND -> {
                    top--;
                    stack[top - 1] &= stack[top];
                }
                case Op.OR -> {
                    top--;
                    stack[top - 1] |= stack[top];
                }
                case Op.XOR -> {
                    top--;
                    stack[top - 1] ^= stack[top];
                }
                case Op.SHL -> {
                    top--;
                    stack[top - 1] <<= stack[top];
                }
                case Op.SHR -> {
                    top--;
                    stack[top - 1] >>= stack[top];
                }
                case Op.LESS -> {
                    top--;
                    stack[top - 1] = stack[top - 1] < stack[top] ? 1 : 0;
                }
                case Op.EQUAL -> {
                    top--;
                    stack[top - 1] = stack[top - 1] == stack[top] ? 1 : 0;
                }
                case Op.NOT -> stack[top - 1] = stack[top - 1] == 0 ? 1 : 0;
                case Op.JUMP -> pc = code[pc];
                case Op.JUMP_IF_ZERO -> {
                    top--;
                    pc = stack[top] == 0 ? code[pc] : pc + 1;
                }
                case Op.CALL -> {
                    frames[depth] = pc + 2;
                    frames[depth + 1] = frame;
                    depth += 2;
                    frame = top - code[pc + 1];
                    pc = code[pc];
                }
                case Op.ENTER -> {
                    for (int n = code[pc++]; n > 0; n--) stack[top++] = 0;
                }
                case Op.RETURN -> {
                    int result = stack[top - 1];
                    if (depth == 0) return new Outcome(result, steps);
                    stack[frame] = result;
                    top = frame + 1;
                    depth -= 2;
                    pc = frames[depth];
                    frame = frames[depth + 1];
                }
                default -> throw new IllegalStateException("bad opcode " + opcode + " at " + (pc - 1));
            }
        }
    }
}
