import java.util.ArrayList;
import java.util.List;

/** Looks for solutions until it has as many as the limit says. */
final class Search {
    private final int limit;
    private final List<byte[]> solutions = new ArrayList<>();
    private int guesses;

    Search(byte[] puzzle, int limit) {
        this.limit = limit;
        visit(Board.of(puzzle));
    }

    /** How many boards were copied. */
    int guesses() {
        return guesses;
    }

    List<byte[]> solutions() {
        return solutions;
    }

    private void visit(Board board) {
        if (!board.propagate()) return;
        if (board.isSolved()) {
            solutions.add(board.digits());
            return;
        }
        int cell = board.tightestCell();
        for (int rest = board.candidates(cell); rest != 0; rest &= rest - 1) {
            guesses++;
            var next = board.copy();
            next.place(cell, Integer.lowestOneBit(rest));
            visit(next);
            if (solutions.size() == limit) return;
        }
    }
}
