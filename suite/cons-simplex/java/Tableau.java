import java.util.Arrays;

/** Column 0 holds the limits, then come the variables, the slacks and the artificials. */
final class Tableau {
    enum Outcome { OPTIMAL, INFEASIBLE, UNBOUNDED, GAVE_UP }

    private static final int PIVOT_LIMIT = 5_000;
    /** What is nearer to 0 than this counts as 0. */
    private static final double EPSILON = 1e-9;
    private static final double INFEASIBLE_ABOVE = 1e-7;
    private static final int NONE = -1;

    private int pivots;
    /** What the objective gains per unit of each column; column 0 is minus its value. */
    private double[] gains;
    private final double[][] rows;
    /** The column of the basic variable of each row. */
    private final int[] basis;
    private final double[] objective;
    private final int firstArtificial;
    private final int width;

    Tableau(Programme programme) {
        objective = programme.objective();
        var constraints = programme.constraints();
        int slacks = (int) constraints.stream().filter(constraint -> constraint.relation() != Programme.Relation.EQUAL).count();
        int artificials = (int) constraints.stream().filter(constraint -> constraint.relation() != Programme.Relation.AT_MOST).count();
        firstArtificial = 1 + objective.length + slacks;
        width = firstArtificial + artificials;
        rows = new double[constraints.size()][width];
        basis = new int[rows.length];
        int slack = 1 + objective.length;
        int artificial = firstArtificial;
        for (int r = 0; r < rows.length; r++) {
            var constraint = constraints.get(r);
            double[] row = rows[r];
            row[0] = constraint.limit();
            System.arraycopy(constraint.coefficients(), 0, row, 1, objective.length);
            basis[r] = constraint.relation() == Programme.Relation.AT_MOST ? slack : artificial;
            switch (constraint.relation()) {
                case AT_MOST -> row[slack++] = 1;
                case AT_LEAST -> {
                    row[slack++] = -1;
                    row[artificial++] = 1;
                }
                case EQUAL -> row[artificial++] = 1;
            }
        }
    }

    int pivots() {
        return pivots;
    }

    double gain(int column) {
        return gains[column];
    }

    Outcome solve() {
        var shortfall = new double[width];
        Arrays.fill(shortfall, firstArtificial, width, -1);
        var feasible = maximise(shortfall);
        if (feasible != Outcome.OPTIMAL) return feasible;
        if (gains[0] > INFEASIBLE_ABOVE) return Outcome.INFEASIBLE;
        dropArtificials();
        var costs = new double[width];
        System.arraycopy(objective, 0, costs, 1, objective.length);
        return maximise(costs);
    }

    /** The value of each variable of the programme. */
    double[] solution() {
        var values = new double[objective.length];
        for (int r = 0; r < rows.length; r++) {
            if (basis[r] <= values.length) values[basis[r] - 1] = rows[r][0];
        }
        return values;
    }

    private Outcome maximise(double[] costs) {
        gains = Arrays.copyOf(costs, rows[0].length);
        for (int r = 0; r < rows.length; r++) subtractMultiple(gains, costs[basis[r]], rows[r]);
        while (true) {
            int entering = enteringColumn();
            if (entering == NONE) return Outcome.OPTIMAL;
            int leaving = leavingRow(entering);
            if (leaving == NONE) return Outcome.UNBOUNDED;
            if (pivots == PIVOT_LIMIT) return Outcome.GAVE_UP;
            pivot(leaving, entering);
        }
    }

    private int enteringColumn() {
        for (int column = 1; column < gains.length; column++) {
            if (gains[column] > EPSILON) return column;
        }
        return NONE;
    }

    private int leavingRow(int entering) {
        int leaving = NONE;
        double smallest = Double.POSITIVE_INFINITY;
        for (int r = 0; r < rows.length; r++) {
            double element = rows[r][entering];
            if (element <= EPSILON) continue;
            double ratio = rows[r][0] / element;
            if (ratio < smallest || leaving != NONE && ratio == smallest && basis[r] < basis[leaving]) {
                leaving = r;
                smallest = ratio;
            }
        }
        return leaving;
    }

    private void pivot(int r, int column) {
        double[] pivotRow = rows[r];
        double element = pivotRow[column];
        for (int c = 0; c < pivotRow.length; c++) pivotRow[c] /= element;
        for (int other = 0; other < rows.length; other++) {
            if (other != r) subtractMultiple(rows[other], rows[other][column], pivotRow);
        }
        subtractMultiple(gains, gains[column], pivotRow);
        basis[r] = column;
        pivots++;
    }

    private void dropArtificials() {
        for (int r = 0; r < rows.length; r++) {
            if (basis[r] < firstArtificial) continue;
            int column = 1;
            while (column < firstArtificial && Math.abs(rows[r][column]) <= EPSILON) column++;
            if (column < firstArtificial) pivot(r, column);
        }
        for (int r = 0; r < rows.length; r++) rows[r] = Arrays.copyOf(rows[r], firstArtificial);
    }

    private static void subtractMultiple(double[] row, double factor, double[] other) {
        if (factor == 0) return;
        for (int c = 0; c < row.length; c++) row[c] -= factor * other[c];
    }
}
