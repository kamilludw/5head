import java.util.ArrayList;
import java.util.Arrays;
import java.util.stream.IntStream;
import lib.Rng;

/**
 * The literal {@code 2 * v} says that variable {@code v} is true, {@code 2 * v + 1} that it is false.
 *
 * @param clauses lists of literals
 */
record Formula(int variables, int[][] clauses) {
    static int isTrue(int variable) {
        return 2 * variable;
    }

    static int isFalse(int variable) {
        return 2 * variable + 1;
    }

    static int negate(int literal) {
        return literal ^ 1;
    }

    static Formula drawRandom(Rng rng) {
        int variables = 110;
        var clauses = new int[468][3];
        for (var clause : clauses) {
            for (int size = 0; size < clause.length; ) {
                int variable = rng.below(variables);
                if (Arrays.stream(clause, 0, size).anyMatch(literal -> literal >> 1 == variable)) continue;
                clause[size++] = rng.below(2) == 0 ? isTrue(variable) : isFalse(variable);
            }
        }
        return new Formula(variables, clauses);
    }

    /** Screens in sight of each other must not show the same creative. */
    static Formula drawColouring(Rng rng) {
        int screens = 120;
        int creatives = 3;
        int pairsInSight = 276;
        // Variable creatives * s + c: screen s shows creative c.
        var clauses = new ArrayList<int[]>();
        clauses.add(new int[] {isTrue(0)});
        for (int screen = 0; screen < screens; screen++) {
            int first = creatives * screen;
            clauses.add(IntStream.range(first, first + creatives).map(Formula::isTrue).toArray());
        }
        for (int n = 0; n < pairsInSight; n++) {
            int a = rng.below(screens);
            int b = (a + 1 + rng.below(screens - 1)) % screens;
            for (int creative = 0; creative < creatives; creative++) {
                clauses.add(new int[] {isFalse(creatives * a + creative), isFalse(creatives * b + creative)});
            }
        }
        return new Formula(screens * creatives, clauses.toArray(int[][]::new));
    }

    /** One creative more than there are slots; no two may share one. */
    static Formula drawPigeonhole(Rng rng) {
        int pigeons = 8;
        int holes = 7;
        // Variable order[holes * p + h]: pigeon p takes hole h.
        int[] order = IntStream.range(0, pigeons * holes).toArray();
        for (int k = order.length - 1; k > 0; k--) {
            int other = rng.below(k + 1);
            int variable = order[k];
            order[k] = order[other];
            order[other] = variable;
        }
        var clauses = new ArrayList<int[]>();
        for (int pigeon = 0; pigeon < pigeons; pigeon++) {
            clauses.add(Arrays.stream(order, holes * pigeon, holes * (pigeon + 1)).map(Formula::isTrue).toArray());
        }
        for (int hole = 0; hole < holes; hole++) {
            for (int a = 0; a < pigeons; a++) {
                for (int b = a + 1; b < pigeons; b++) {
                    clauses.add(new int[] {isFalse(order[holes * a + hole]), isFalse(order[holes * b + hole])});
                }
            }
        }
        return new Formula(order.length, clauses.toArray(int[][]::new));
    }
}
