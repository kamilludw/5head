internal static class Machine
{
    private const int MemoryWords = 1024;
    private const int StackWords = 4096;
    private const int FrameWords = 1024;

    public static (int Result, int Steps) Execute(int[] code, int[] args)
    {
        var memory = new int[MemoryWords];
        var stack = new int[StackWords];
        // Program counter and frame of every open call.
        var frames = new int[FrameWords];
        args.CopyTo(stack, 0);
        var top = args.Length;
        var frame = 0;
        var depth = 0;
        var pc = 0;
        var steps = 0;
        while (true)
        {
            steps++;
            var op = (Op)code[pc++];
            switch (op)
            {
                case Op.Push:
                    stack[top++] = code[pc++];
                    break;
                case Op.Get:
                    stack[top++] = stack[frame + code[pc++]];
                    break;
                case Op.Set:
                    stack[frame + code[pc++]] = stack[--top];
                    break;
                case Op.Load:
                    stack[top - 1] = memory[stack[top - 1] & (MemoryWords - 1)];
                    break;
                case Op.Store:
                    top -= 2;
                    memory[stack[top] & (MemoryWords - 1)] = stack[top + 1];
                    break;
                case Op.Add:
                    top--;
                    stack[top - 1] += stack[top];
                    break;
                case Op.Sub:
                    top--;
                    stack[top - 1] -= stack[top];
                    break;
                case Op.Mul:
                    top--;
                    stack[top - 1] *= stack[top];
                    break;
                case Op.Div:
                    top--;
                    stack[top - 1] = Divide(stack[top - 1], stack[top]);
                    break;
                case Op.Rem:
                    top--;
                    stack[top - 1] = Remainder(stack[top - 1], stack[top]);
                    break;
                case Op.And:
                    top--;
                    stack[top - 1] &= stack[top];
                    break;
                case Op.Or:
                    top--;
                    stack[top - 1] |= stack[top];
                    break;
                case Op.Xor:
                    top--;
                    stack[top - 1] ^= stack[top];
                    break;
                case Op.Shl:
                    top--;
                    stack[top - 1] <<= stack[top];
                    break;
                case Op.Shr:
                    top--;
                    stack[top - 1] >>= stack[top];
                    break;
                case Op.Less:
                    top--;
                    stack[top - 1] = stack[top - 1] < stack[top] ? 1 : 0;
                    break;
                case Op.Equal:
                    top--;
                    stack[top - 1] = stack[top - 1] == stack[top] ? 1 : 0;
                    break;
                case Op.Not:
                    stack[top - 1] = stack[top - 1] == 0 ? 1 : 0;
                    break;
                case Op.Jump:
                    pc = code[pc];
                    break;
                case Op.JumpIfZero:
                    top--;
                    pc = stack[top] == 0 ? code[pc] : pc + 1;
                    break;
                case Op.Call:
                    frames[depth] = pc + 2;
                    frames[depth + 1] = frame;
                    depth += 2;
                    frame = top - code[pc + 1];
                    pc = code[pc];
                    break;
                case Op.Enter:
                    for (var n = code[pc++]; n > 0; n--) stack[top++] = 0;
                    break;
                case Op.Return:
                    var result = stack[top - 1];
                    if (depth == 0) return (result, steps);
                    stack[frame] = result;
                    top = frame + 1;
                    depth -= 2;
                    pc = frames[depth];
                    frame = frames[depth + 1];
                    break;
                default:
                    throw new InvalidOperationException($"bad opcode {op} at {pc - 1}");
            }
        }
    }

    // .NET throws where -2^31 / -1 should wrap.
    private static int Divide(int left, int right) => right switch
    {
        0 => 0,
        -1 => -left,
        _ => left / right,
    };

    private static int Remainder(int left, int right) => right is 0 or -1 ? 0 : left % right;
}
