internal enum Op
{
    Push, Get, Set, Load, Store,
    Add, Sub, Mul, Div, Rem, And, Or, Xor, Shl, Shr, Less, Equal, Not,
    Jump, JumpIfZero, Call, Enter, Return,
}

internal abstract record Expression
{
    public sealed record Number(int Value) : Expression;
    public sealed record Variable(string Name) : Expression;
    public sealed record Load(Expression Index) : Expression;
    public sealed record Not(Expression Operand) : Expression;
    public sealed record Call(string Target, params Expression[] Args) : Expression;
    /// <param name="Operation">From <c>Add</c> to <c>Equal</c>.</param>
    public sealed record Binary(Op Operation, Expression Left, Expression Right) : Expression;
}

internal abstract record Statement
{
    public sealed record Set(string Name, Expression Value) : Statement;
    public sealed record Store(Expression Index, Expression Value) : Statement;
    public sealed record If(Expression Condition, Statement[] Then, Statement[] Otherwise) : Statement;
    public sealed record While(Expression Condition, Statement[] Body) : Statement;
    public sealed record Return(Expression Value) : Statement;
}

internal sealed record Function(string Name, string[] Parameters, Statement[] Body);
