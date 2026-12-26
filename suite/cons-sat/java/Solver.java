import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.Comparator;
import java.util.stream.IntStream;
import java.util.stream.Stream;

final class Solver {
    private static final int DECISION_LIMIT = 20_000;
    private static final byte UNSET = 0;
    private static final byte TRUE = 1;
    private static final byte FALSE = 2;

    enum Outcome { HOLDS, CANNOT_HOLD, GAVE_UP }

    /** What became of a clause when one of its watched literals turned false. */
    private enum Visit { MOVED, KEPT, CONFLICT }

    /**
     * @param mark the length of the trail before it
     * @param turned whether the other value has failed already
     */
    private record Decision(int mark, boolean turned) {}

    int decisions;
    int propagated;
    int conflicts;

    /** Per literal: unset, true or false. */
    private final byte[] values;
    private final int[][] clauses;
    /** Per literal, the clauses that have it in one of their first two places. */
    private final IntList[] watches;
    /** The literals set, in order. */
    private final IntList trail = new IntList();
    /** How much of the trail has been propagated. */
    private int done;
    private final ArrayDeque<Decision> open = new ArrayDeque<>();
    /** The literal to try first for each variable, in the order in which they are decided. */
    private final int[] preferences;

    Solver(Formula formula) {
        int literals = 2 * formula.variables();
        values = new byte[literals];
        clauses = Arrays.stream(formula.clauses()).map(int[]::clone).toArray(int[][]::new);
        watches = Stream.generate(IntList::new).limit(literals).toArray(IntList[]::new);
        var points = new int[literals];
        for (int c = 0; c < clauses.length; c++) {
            int[] clause = clauses[c];
            for (int literal : clause) points[literal] += 64 >> clause.length;
            if (clause.length < 2) continue;
            watches[clause[0]].add(c);
            watches[clause[1]].add(c);
        }
        preferences = IntStream.range(0, formula.variables())
                .map(v -> points[Formula.isTrue(v)] >= points[Formula.isFalse(v)] ? Formula.isTrue(v) : Formula.isFalse(v))
                .boxed()
                .sorted(Comparator.<Integer>comparingInt(literal -> -points[literal] - points[Formula.negate(literal)]).thenComparing(Comparator.naturalOrder()))
                .mapToInt(Integer::intValue)
                .toArray();
    }

    boolean isSet(int literal) {
        return values[literal] == TRUE;
    }

    Outcome solve() {
        for (var clause : clauses) {
            if (clause.length != 1 || values[clause[0]] == TRUE) continue;
            if (values[clause[0]] == FALSE) return Outcome.CANNOT_HOLD;
            set(clause[0]);
        }
        while (true) {
            while (!propagate()) {
                conflicts++;
                if (!turnLastDecision()) return Outcome.CANNOT_HOLD;
            }
            int next = 0;
            while (next < preferences.length && values[preferences[next]] != UNSET) next++;
            if (next == preferences.length) return Outcome.HOLDS;
            if (decisions == DECISION_LIMIT) return Outcome.GAVE_UP;
            decisions++;
            open.push(new Decision(trail.size(), false));
            set(preferences[next]);
        }
    }

    private void set(int literal) {
        values[literal] = TRUE;
        values[Formula.negate(literal)] = FALSE;
        trail.add(literal);
    }

    /** Sets all that follows from the trail; false on a conflict. */
    private boolean propagate() {
        while (done < trail.size()) {
            int falseLiteral = Formula.negate(trail.get(done++));
            // Nothing joins this list on the way: a clause only moves to a literal that is not false.
            var watchers = watches[falseLiteral];
            int staying = 0;
            boolean conflict = false;
            for (int n = 0; n < watchers.size(); n++) {
                int c = watchers.get(n);
                var visit = conflict ? Visit.KEPT : visit(c, falseLiteral);
                if (visit == Visit.MOVED) continue;
                conflict |= visit == Visit.CONFLICT;
                watchers.set(staying++, c);
            }
            watchers.truncate(staying);
            if (conflict) return false;
        }
        return true;
    }

    private Visit visit(int c, int falseLiteral) {
        int[] clause = clauses[c];
        if (clause[0] == falseLiteral) {
            clause[0] = clause[1];
            clause[1] = falseLiteral;
        }
        int first = clause[0];
        if (values[first] == TRUE) return Visit.KEPT;
        for (int k = 2; k < clause.length; k++) {
            int literal = clause[k];
            if (values[literal] == FALSE) continue;
            clause[1] = literal;
            clause[k] = falseLiteral;
            watches[literal].add(c);
            return Visit.MOVED;
        }
        if (values[first] == FALSE) return Visit.CONFLICT;
        propagated++;
        set(first);
        return Visit.KEPT;
    }

    /** Goes back to the last decision with a value left to try, and tries it; false if there is none. */
    private boolean turnLastDecision() {
        while (!open.isEmpty()) {
            var last = open.pop();
            int decided = trail.get(last.mark);
            for (int n = last.mark; n < trail.size(); n++) {
                values[trail.get(n)] = UNSET;
                values[Formula.negate(trail.get(n))] = UNSET;
            }
            trail.truncate(last.mark);
            done = last.mark;
            if (last.turned) continue;
            open.push(new Decision(last.mark, true));
            set(Formula.negate(decided));
            return true;
        }
        return false;
    }
}
