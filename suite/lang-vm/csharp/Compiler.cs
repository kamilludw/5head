internal sealed class Compiler
{
    private readonly List<int> code = [];
    private readonly Dictionary<string, int> addresses = [];
    /// <summary>Operands that wait for the address of a function.</summary>
    private readonly List<(int At, string Target)> calls = [];
    private readonly Dictionary<string, int> slots = [];

    private Compiler() { }

    public static int[] Compile(Function[] program)
    {
        var compiler = new Compiler();
        foreach (var function in program) compiler.AddFunction(function);
        foreach (var (at, target) in compiler.calls) compiler.code[at] = compiler.addresses[target];
        return [.. compiler.code];
    }

    private void AddFunction(Function function)
    {
        addresses[function.Name] = code.Count;
        slots.Clear();
        foreach (var parameter in function.Parameters) slots[parameter] = slots.Count;
        var variableCount = AddWithGap(Op.Enter);
        AddStatements(function.Body);
        Add(Op.Push, 0);
        Add(Op.Return);
        code[variableCount] = slots.Count - function.Parameters.Length;
    }

    private void AddStatements(Statement[] statements)
    {
        foreach (var statement in statements) AddStatement(statement);
    }

    private void AddStatement(Statement statement)
    {
        switch (statement)
        {
            case Statement.Set(var name, var value):
                AddExpression(value);
                slots.TryAdd(name, slots.Count);
                Add(Op.Set, slots[name]);
                break;
            case Statement.Store(var index, var value):
                AddExpression(index);
                AddExpression(value);
                Add(Op.Store);
                break;
            case Statement.If(var condition, var then, var otherwise):
                AddExpression(condition);
                var toOtherwise = AddWithGap(Op.JumpIfZero);
                AddStatements(then);
                if (otherwise.Length == 0)
                {
                    Land(toOtherwise);
                    break;
                }
                var toEnd = AddWithGap(Op.Jump);
                Land(toOtherwise);
                AddStatements(otherwise);
                Land(toEnd);
                break;
            case Statement.While(var condition, var body):
                var start = code.Count;
                AddExpression(condition);
                var toExit = AddWithGap(Op.JumpIfZero);
                AddStatements(body);
                Add(Op.Jump, start);
                Land(toExit);
                break;
            case Statement.Return(var value):
                AddExpression(value);
                Add(Op.Return);
                break;
        }
    }

    private void AddExpression(Expression expression)
    {
        switch (expression)
        {
            case Expression.Number(var value):
                Add(Op.Push, value);
                break;
            case Expression.Variable(var name):
                Add(Op.Get, slots[name]);
                break;
            case Expression.Load(var index):
                AddExpression(index);
                Add(Op.Load);
                break;
            case Expression.Not(var operand):
                AddExpression(operand);
                Add(Op.Not);
                break;
            case Expression.Call(var target, var args):
                foreach (var arg in args) AddExpression(arg);
                calls.Add((AddWithGap(Op.Call), target));
                code.Add(args.Length);
                break;
            case Expression.Binary(var operation, var left, var right):
                AddExpression(left);
                AddExpression(right);
                Add(operation);
                break;
        }
    }

    private void Add(Op op) => code.Add((int)op);

    private void Add(Op op, int operand)
    {
        Add(op);
        code.Add(operand);
    }

    /// <summary>Returns where the operand belongs that is not known yet.</summary>
    private int AddWithGap(Op op)
    {
        Add(op, 0);
        return code.Count - 1;
    }

    private void Land(int at) => code[at] = code.Count;
}
