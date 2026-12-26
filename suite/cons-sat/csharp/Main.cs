using FiveHead;

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < 8; n++) HashSolution(hash, Formula.DrawRandom(rng));
    for (var n = 0; n < 10; n++) HashSolution(hash, Formula.DrawColouring(rng));
    HashSolution(hash, Formula.DrawPigeonhole(rng));
    return hash.Value;
});

static void HashSolution(Hash hash, Formula formula)
{
    var solver = new Solver(formula);
    var outcome = solver.Solve();
    hash.AddInt((int)outcome);
    hash.AddInt(solver.Decisions);
    hash.AddInt(solver.Propagated);
    hash.AddInt(solver.Conflicts);
    if (outcome != Outcome.Holds) return;
    hash.AddInt(formula.Clauses.Count(clause => clause.Any(solver.IsSet)));
    for (var v = 0; v < formula.Variables; v++) hash.AddInt(solver.IsSet(Literal.True(v)) ? 1 : 0);
}

/// <summary>2 * v says that variable v is true, 2 * v + 1 that it is false.</summary>
internal static class Literal
{
    public static int True(int variable) => 2 * variable;
    public static int False(int variable) => 2 * variable + 1;
    public static int Negate(int literal) => literal ^ 1;
}

/// <param name="Clauses">Lists of literals.</param>
internal sealed record Formula(int Variables, int[][] Clauses)
{
    public static Formula DrawRandom(Rng rng)
    {
        const int Variables = 110;
        var clauses = new int[468][];
        for (var n = 0; n < clauses.Length; n++)
        {
            var clause = new List<int>(3);
            while (clause.Count < 3)
            {
                var variable = rng.Below(Variables);
                if (clause.Contains(Literal.True(variable)) || clause.Contains(Literal.False(variable))) continue;
                clause.Add(rng.Below(2) == 0 ? Literal.True(variable) : Literal.False(variable));
            }
            clauses[n] = [.. clause];
        }
        return new Formula(Variables, clauses);
    }

    /// <summary>Screens in sight of each other must not show the same creative.</summary>
    public static Formula DrawColouring(Rng rng)
    {
        const int Screens = 120;
        const int Creatives = 3;
        const int PairsInSight = 276;
        var clauses = new List<int[]> { new[] { Literal.True(Shows(0, 0)) } };
        for (var screen = 0; screen < Screens; screen++)
        {
            clauses.Add([Literal.True(Shows(screen, 0)), Literal.True(Shows(screen, 1)), Literal.True(Shows(screen, 2))]);
        }
        for (var n = 0; n < PairsInSight; n++)
        {
            var a = rng.Below(Screens);
            var b = (a + 1 + rng.Below(Screens - 1)) % Screens;
            for (var creative = 0; creative < Creatives; creative++) clauses.Add([Literal.False(Shows(a, creative)), Literal.False(Shows(b, creative))]);
        }
        return new Formula(Screens * Creatives, [.. clauses]);

        static int Shows(int screen, int creative) => Creatives * screen + creative;
    }

    /// <summary>One creative more than there are slots; no two may share one.</summary>
    public static Formula DrawPigeonhole(Rng rng)
    {
        const int Pigeons = 8;
        const int Holes = 7;
        var variables = Enumerable.Range(0, Pigeons * Holes).ToArray();
        for (var k = variables.Length - 1; k > 0; k--)
        {
            var other = rng.Below(k + 1);
            (variables[k], variables[other]) = (variables[other], variables[k]);
        }
        var clauses = new List<int[]>();
        for (var pigeon = 0; pigeon < Pigeons; pigeon++)
        {
            clauses.Add([.. Enumerable.Range(0, Holes).Select(hole => Literal.True(Takes(pigeon, hole)))]);
        }
        for (var hole = 0; hole < Holes; hole++)
        {
            for (var a = 0; a < Pigeons; a++)
            {
                for (var b = a + 1; b < Pigeons; b++) clauses.Add([Literal.False(Takes(a, hole)), Literal.False(Takes(b, hole))]);
            }
        }
        return new Formula(variables.Length, [.. clauses]);

        int Takes(int pigeon, int hole) => variables[Holes * pigeon + hole];
    }
}

internal enum Outcome { Holds, CannotHold, GaveUp }

internal sealed class Solver
{
    private const int DecisionLimit = 20_000;

    private enum State : byte { Unset, True, False }

    /// <summary>What became of a clause when one of its watched literals turned false.</summary>
    private enum Visit { Moved, Kept, Conflict }

    /// <param name="Mark">The length of the trail before it.</param>
    /// <param name="Turned">Whether the other value has failed already.</param>
    private readonly record struct Decision(int Mark, bool Turned);

    /// <summary>Per literal.</summary>
    private readonly State[] values;
    private readonly int[][] clauses;
    /// <summary>Per literal, the clauses that have it in one of their first two places.</summary>
    private readonly List<int>[] watches;
    /// <summary>The literals set, in order.</summary>
    private readonly List<int> trail = [];
    /// <summary>How much of the trail has been propagated.</summary>
    private int done;
    private readonly Stack<Decision> open = new();
    /// <summary>The literal to try first for each variable, in the order in which they are decided.</summary>
    private readonly int[] preferences;

    public Solver(Formula formula)
    {
        var literals = 2 * formula.Variables;
        values = new State[literals];
        clauses = Array.ConvertAll(formula.Clauses, clause => clause.ToArray());
        watches = new List<int>[literals];
        for (var literal = 0; literal < literals; literal++) watches[literal] = [];
        var points = new int[literals];
        for (var c = 0; c < clauses.Length; c++)
        {
            var clause = clauses[c];
            foreach (var literal in clause) points[literal] += 64 >> clause.Length;
            if (clause.Length < 2) continue;
            watches[clause[0]].Add(c);
            watches[clause[1]].Add(c);
        }
        preferences =
        [
            .. Enumerable.Range(0, formula.Variables)
                .Select(v => points[Literal.True(v)] >= points[Literal.False(v)] ? Literal.True(v) : Literal.False(v))
                .OrderByDescending(literal => points[literal] + points[Literal.Negate(literal)])
                .ThenBy(literal => literal),
        ];
    }

    public int Decisions { get; private set; }
    public int Propagated { get; private set; }
    public int Conflicts { get; private set; }

    public bool IsSet(int literal) => values[literal] == State.True;

    public Outcome Solve()
    {
        foreach (var clause in clauses)
        {
            if (clause is not [var literal] || values[literal] == State.True) continue;
            if (values[literal] == State.False) return Outcome.CannotHold;
            Set(literal);
        }
        while (true)
        {
            while (!Propagate())
            {
                Conflicts++;
                if (!TurnLastDecision()) return Outcome.CannotHold;
            }
            var next = Array.FindIndex(preferences, literal => values[literal] == State.Unset);
            if (next == -1) return Outcome.Holds;
            if (Decisions == DecisionLimit) return Outcome.GaveUp;
            Decisions++;
            open.Push(new Decision(trail.Count, Turned: false));
            Set(preferences[next]);
        }
    }

    private void Set(int literal)
    {
        values[literal] = State.True;
        values[Literal.Negate(literal)] = State.False;
        trail.Add(literal);
    }

    /// <summary>Sets all that follows from the trail; false on a conflict.</summary>
    private bool Propagate()
    {
        while (done < trail.Count)
        {
            var falseLiteral = Literal.Negate(trail[done++]);
            // Nothing joins this list on the way: a clause only moves to a literal that is not false.
            var watchers = watches[falseLiteral];
            var staying = 0;
            var conflict = false;
            for (var n = 0; n < watchers.Count; n++)
            {
                var c = watchers[n];
                var visit = conflict ? Visit.Kept : VisitClause(c, falseLiteral);
                if (visit == Visit.Moved) continue;
                conflict |= visit == Visit.Conflict;
                watchers[staying++] = c;
            }
            watchers.RemoveRange(staying, watchers.Count - staying);
            if (conflict) return false;
        }
        return true;
    }

    private Visit VisitClause(int c, int falseLiteral)
    {
        var clause = clauses[c];
        if (clause[0] == falseLiteral) (clause[0], clause[1]) = (clause[1], clause[0]);
        var first = clause[0];
        if (values[first] == State.True) return Visit.Kept;
        for (var k = 2; k < clause.Length; k++)
        {
            var literal = clause[k];
            if (values[literal] == State.False) continue;
            (clause[1], clause[k]) = (literal, falseLiteral);
            watches[literal].Add(c);
            return Visit.Moved;
        }
        if (values[first] == State.False) return Visit.Conflict;
        Propagated++;
        Set(first);
        return Visit.Kept;
    }

    /// <summary>Goes back to the last decision with a value left to try, and tries it; false if there is none.</summary>
    private bool TurnLastDecision()
    {
        while (open.TryPop(out var decision))
        {
            var (mark, turned) = decision;
            var decided = trail[mark];
            for (var n = mark; n < trail.Count; n++)
            {
                values[trail[n]] = State.Unset;
                values[Literal.Negate(trail[n])] = State.Unset;
            }
            trail.RemoveRange(mark, trail.Count - mark);
            done = mark;
            if (turned) continue;
            open.Push(new Decision(mark, Turned: true));
            Set(Literal.Negate(decided));
            return true;
        }
        return false;
    }
}
