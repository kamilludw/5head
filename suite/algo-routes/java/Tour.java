/** A closed tour, improved step by step. */
final class Tour {
    private static final int MOVE_LIMIT = 120;
    private static final int LONGEST_RUN = 3;

    private final Distances distances;
    /** The first stop never moves. */
    private final int[] order;
    private int twoOptMoves;
    private int orOptMoves;

    Tour(Distances distances) {
        this.distances = distances;
        order = visitNearest(distances);
    }

    private static int[] visitNearest(Distances distances) {
        var order = new int[distances.size()];
        var isVisited = new boolean[order.length];
        isVisited[0] = true;
        for (int n = 1; n < order.length; n++) {
            int nearest = 0;
            int least = Integer.MAX_VALUE;
            for (int stop = 0; stop < order.length; stop++) {
                int distance = distances.between(order[n - 1], stop);
                if (isVisited[stop] || distance >= least) continue;
                nearest = stop;
                least = distance;
            }
            order[n] = nearest;
            isVisited[nearest] = true;
        }
        return order;
    }

    int[] order() {
        return order;
    }

    int twoOptMoves() {
        return twoOptMoves;
    }

    int orOptMoves() {
        return orOptMoves;
    }

    int length() {
        int length = 0;
        for (int i = 0; i < order.length; i++) length += distances.between(at(i), at(i + 1));
        return length;
    }

    void improve() {
        while (true) {
            int before = moves();
            twoOpt();
            orOpt();
            if (moves() == before || moves() == MOVE_LIMIT) return;
        }
    }

    private int moves() {
        return twoOptMoves + orOptMoves;
    }

    /** The stop at a position; the last is followed by the first. */
    private int at(int position) {
        return order[position == order.length ? 0 : position];
    }

    /** Turns the stops from one position up to another. */
    private void reverse(int from, int end) {
        for (int i = from, j = end - 1; i < j; i++, j--) {
            int stop = order[i];
            order[i] = order[j];
            order[j] = stop;
        }
    }

    private void twoOpt() {
        for (int i = 0; i < order.length; i++) {
            for (int j = i + 2; j < order.length; j++) {
                if (moves() == MOVE_LIMIT) return;
                int a = at(i);
                int b = at(i + 1);
                int c = at(j);
                int d = at(j + 1);
                int now = distances.between(a, b) + distances.between(c, d);
                if (distances.between(a, c) + distances.between(b, d) >= now) continue;
                reverse(i + 1, j + 1);
                twoOptMoves++;
            }
        }
    }

    private void orOpt() {
        for (int length = 1; length <= LONGEST_RUN; length++) {
            for (int start = 1; start + length <= order.length; start++) {
                if (moves() == MOVE_LIMIT) return;
                if (moveRun(start, length)) orOptMoves++;
            }
        }
    }

    /** Moves the run to where it adds least to the tour, if that is a gain. */
    private boolean moveRun(int start, int length) {
        int end = start + length;
        int before = at(start - 1);
        int first = at(start);
        int last = at(end - 1);
        int after = at(end);
        int least = distances.between(before, first) + distances.between(last, after) - distances.between(before, after);
        int target = -1;
        boolean isTurned = false;
        for (int i = 0; i < order.length; i++) {
            if (i >= start - 1 && i < end) continue;
            int from = at(i);
            int to = at(i + 1);
            int leg = distances.between(from, to);
            int added = distances.between(from, first) + distances.between(last, to) - leg;
            if (added < least) {
                least = added;
                target = i;
                isTurned = false;
            }
            int addedTurned = distances.between(from, last) + distances.between(first, to) - leg;
            if (addedTurned < least) {
                least = addedTurned;
                target = i;
                isTurned = true;
            }
        }
        if (target == -1) return false;

        // Turning the run and what it passes over swaps the two, but leaves both backwards.
        int landing;
        if (target < start) {
            landing = target + 1;
            reverse(landing, end);
            reverse(landing + length, end);
        } else {
            landing = target + 1 - length;
            reverse(start, target + 1);
            reverse(start, landing);
        }
        if (!isTurned) reverse(landing, landing + length);
        return true;
    }
}
