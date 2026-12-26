using FiveHead;
using static Expression;
using static Statement;

internal static class Programs
{
    private const int Loops = 1500;

    private static readonly string[] Variables = ["a", "b", "c", "d"];
    private static readonly string[] Counters = ["i", "j"];
    private static readonly string[] Helpers = ["first", "second"];

    /// <summary>How many primes are below <c>limit</c>, <c>limit - 1</c>, ...: <c>rounds</c> limits.</summary>
    public static readonly Function[] Primes = [
        new("primes", ["limit", "rounds"], [
            new Set("total", new Number(0)),
            new While(Less(new Number(0), new Variable("rounds")), [
                AddTo("total", new Call("sieve", new Variable("limit"))),
                AddTo("limit", new Number(-1)),
                AddTo("rounds", new Number(-1)),
            ]),
            new Return(new Variable("total")),
        ]),
        new("sieve", ["limit"], [
            new Set("n", new Number(0)),
            new While(Less(new Variable("n"), new Variable("limit")), [
                new Store(new Variable("n"), new Number(0)),
                AddTo("n", new Number(1)),
            ]),
            new Set("count", new Number(0)),
            new Set("n", new Number(2)),
            new While(Less(new Variable("n"), new Variable("limit")), [
                new If(new Not(new Load(new Variable("n"))), [
                    AddTo("count", new Number(1)),
                    new Set("multiple", new Binary(Op.Mul, new Variable("n"), new Variable("n"))),
                    new While(Less(new Variable("multiple"), new Variable("limit")), [
                        new Store(new Variable("multiple"), new Number(1)),
                        AddTo("multiple", new Variable("n")),
                    ]),
                ], []),
                AddTo("n", new Number(1)),
            ]),
            new Return(new Variable("count")),
        ]),
    ];

    public static readonly Function[] Fib = [
        new("fib", ["n"], [
            new If(Less(new Variable("n"), new Number(2)), [new Return(new Variable("n"))], []),
            new Return(new Binary(Op.Add, FibBefore(1), FibBefore(2))),
        ]),
    ];

    public static Function[] Draw(Rng rng)
    {
        var first = DrawHelper(rng, Helpers[0]);
        var second = DrawHelper(rng, Helpers[1]);
        var body = new List<Statement>();
        var known = new List<string> { "seed" };
        foreach (var name in Variables)
        {
            body.Add(new Set(name, DrawExpression(rng, 1, [.. known], true)));
            known.Add(name);
        }
        body.Add(new Set("n", new Number(0)));
        var count = 4 + rng.Below(4);
        body.Add(new While(Less(new Variable("n"), new Number(Loops)), [.. DrawStatements(rng, count, 0, ["n"]), AddTo("n", new Number(1))]));
        var mixed = Variables.Select(Expression (name) => new Variable(name)).Aggregate((left, right) => new Binary(Op.Xor, left, right));
        body.Add(new Return(new Binary(Op.Xor, mixed, new Load(new Variable("a")))));
        return [new Function("main", ["seed"], [.. body]), first, second];
    }

    private static Binary Less(Expression left, Expression right) => new(Op.Less, left, right);

    private static Set AddTo(string name, Expression value) => new(name, new Binary(Op.Add, new Variable(name), value));

    private static Call FibBefore(int distance) => new("fib", new Binary(Op.Sub, new Variable("n"), new Number(distance)));

    private static Function DrawHelper(Rng rng, string name)
    {
        string[] parameters = ["x", "y"];
        return new Function(name, parameters, [
            new If(DrawExpression(rng, 2, parameters, false), [new Return(DrawExpression(rng, 3, parameters, false))], []),
            new Return(DrawExpression(rng, 3, parameters, false)),
        ]);
    }

    /// <summary>Draws an expression over the variables; only with <paramref name="calls"/> does it call the helpers.</summary>
    private static Expression DrawExpression(Rng rng, int depth, string[] variables, bool calls)
    {
        if (depth == 0 || rng.Below(4) == 0)
            return rng.Below(3) == 0 ? new Number(rng.Below(2000) - 1000) : new Variable(variables[rng.Below(variables.Length)]);
        return rng.Below(12) switch
        {
            0 => new Load(DrawPart()),
            1 => new Not(DrawPart()),
            2 when calls => new Call(Helpers[rng.Below(2)], DrawPart(), DrawPart()),
            _ => new Binary(Op.Add + rng.Below(Op.Equal - Op.Add + 1), DrawPart(), DrawPart()),
        };

        Expression DrawPart() => DrawExpression(rng, depth - 1, variables, calls);
    }

    private static Statement[] DrawStatements(Rng rng, int count, int nesting, string[] counters) =>
        [.. Enumerable.Range(0, count).SelectMany(_ => DrawStatement(rng, nesting, counters))];

    /// <summary>A loop is two statements.</summary>
    /// <param name="counters">Those of the loops around.</param>
    private static Statement[] DrawStatement(Rng rng, int nesting, string[] counters)
    {
        string[] variables = [.. Variables, .. counters];
        switch (rng.Below(8))
        {
            case 0:
                return [new Store(DrawExpression(rng, 2, variables, true), DrawExpression(rng, 2, variables, true))];
            case 1 or 2 when nesting < 2:
                return [new If(DrawExpression(rng, 2, variables, true), DrawStatements(rng, 1 + rng.Below(3), nesting + 1, counters), DrawStatements(rng, rng.Below(3), nesting + 1, counters))];
            case 3 when nesting < 2:
                var counter = Counters[nesting];
                var condition = Less(new Variable(counter), new Number(2 + rng.Below(5)));
                var body = DrawStatements(rng, 1 + rng.Below(3), nesting + 1, [.. counters, counter]);
                return [new Set(counter, new Number(0)), new While(condition, [.. body, AddTo(counter, new Number(1))])];
            default:
                return [new Set(Variables[rng.Below(4)], DrawExpression(rng, 3, variables, true))];
        }
    }
}
