internal enum Outcome
{
    Optimal,
    Infeasible,
    Unbounded,
    GaveUp,
}

/// <summary>Column 0 holds the limits, then come the variables, the slacks and the artificials.</summary>
internal sealed class Tableau
{
    private const int PivotLimit = 5_000;

    /// <summary>What is nearer to 0 than this counts as 0.</summary>
    private const double Epsilon = 1e-9;
    private const double InfeasibleAbove = 1e-7;

    private readonly double[] objective;
    private readonly double[][] rows;

    /// <summary>The column of the basic variable of each row.</summary>
    private readonly int[] basis;
    private readonly int firstArtificial;
    private readonly int width;

    public int Pivots { get; private set; }

    /// <summary>What the objective gains per unit of each column; column 0 is minus its value.</summary>
    public double[] Gains { get; private set; } = [];

    public Tableau(Programme programme)
    {
        objective = programme.Objective;
        var constraints = programme.Constraints;
        firstArtificial = 1 + objective.Length + constraints.Count(constraint => constraint.Relation != Relation.Equal);
        width = firstArtificial + constraints.Count(constraint => constraint.Relation != Relation.AtMost);
        rows = new double[constraints.Count][];
        basis = new int[constraints.Count];
        var slack = 1 + objective.Length;
        var artificial = firstArtificial;
        for (var r = 0; r < rows.Length; r++)
        {
            var (coefficients, relation, limit) = constraints[r];
            var row = new double[width];
            row[0] = limit;
            coefficients.CopyTo(row, 1);
            basis[r] = relation == Relation.AtMost ? slack : artificial;
            if (relation != Relation.AtMost) row[artificial++] = 1;
            if (relation != Relation.Equal) row[slack++] = relation == Relation.AtMost ? 1 : -1;
            rows[r] = row;
        }
    }

    public Outcome Solve()
    {
        var shortfall = new double[width];
        shortfall.AsSpan(firstArtificial).Fill(-1);
        var feasible = Maximise(shortfall);
        if (feasible != Outcome.Optimal) return feasible;
        if (Gains[0] > InfeasibleAbove) return Outcome.Infeasible;
        DropArtificials();
        var costs = new double[width];
        objective.CopyTo(costs, 1);
        return Maximise(costs);
    }

    /// <summary>The value of each variable of the programme.</summary>
    public double[] Solution()
    {
        var values = new double[objective.Length];
        for (var r = 0; r < rows.Length; r++)
        {
            if (basis[r] <= values.Length) values[basis[r] - 1] = rows[r][0];
        }
        return values;
    }

    private Outcome Maximise(double[] costs)
    {
        Gains = costs[..rows[0].Length];
        for (var r = 0; r < rows.Length; r++) SubtractMultiple(Gains, costs[basis[r]], rows[r]);
        while (true)
        {
            var entering = Array.FindIndex(Gains, 1, gain => gain > Epsilon);
            if (entering < 0) return Outcome.Optimal;
            if (LeavingRow(entering) is not { } leaving) return Outcome.Unbounded;
            if (Pivots == PivotLimit) return Outcome.GaveUp;
            Pivot(leaving, entering);
        }
    }

    private int? LeavingRow(int entering)
    {
        int? leaving = null;
        var smallest = double.PositiveInfinity;
        for (var r = 0; r < rows.Length; r++)
        {
            var element = rows[r][entering];
            if (element <= Epsilon) continue;
            var ratio = rows[r][0] / element;
            if (ratio < smallest || leaving is { } best && ratio == smallest && basis[r] < basis[best])
            {
                leaving = r;
                smallest = ratio;
            }
        }
        return leaving;
    }

    private void Pivot(int r, int column)
    {
        var pivotRow = rows[r];
        var element = pivotRow[column];
        for (var c = 0; c < pivotRow.Length; c++) pivotRow[c] /= element;
        for (var other = 0; other < rows.Length; other++)
        {
            if (other != r) SubtractMultiple(rows[other], rows[other][column], pivotRow);
        }
        SubtractMultiple(Gains, Gains[column], pivotRow);
        basis[r] = column;
        Pivots++;
    }

    private void DropArtificials()
    {
        for (var r = 0; r < rows.Length; r++)
        {
            if (basis[r] < firstArtificial) continue;
            var column = Array.FindIndex(rows[r], 1, firstArtificial - 1, element => Math.Abs(element) > Epsilon);
            if (column >= 0) Pivot(r, column);
        }
        for (var r = 0; r < rows.Length; r++) rows[r] = rows[r][..firstArtificial];
    }

    private static void SubtractMultiple(Span<double> row, double factor, ReadOnlySpan<double> other)
    {
        if (factor == 0) return;
        for (var c = 0; c < row.Length; c++) row[c] -= factor * other[c];
    }
}
