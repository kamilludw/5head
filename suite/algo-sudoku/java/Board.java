import java.util.stream.IntStream;

final class Board {
    static final int CELLS = 81;

    private static final int ALL_DIGITS = 0b1_1111_1111;
    /** The row, the column and the box of each cell, as units: rows 0-8, columns 9-17, boxes 18-26. */
    private static final int[][] UNITS_OF = IntStream.range(0, CELLS)
            .mapToObj(cell -> new int[] {cell / 9, 9 + cell % 9, 18 + cell / 27 * 3 + cell % 9 / 3})
            .toArray(int[][]::new);
    /** Ascending. */
    private static final int[][] CELLS_OF = IntStream.range(0, 27).mapToObj(Board::findCells).toArray(int[][]::new);

    private final byte[] digits;
    /** For each unit the digits it has; bit {@code d - 1} is digit d. */
    private final int[] used;
    private int open;

    private Board(byte[] digits, int[] used, int open) {
        this.digits = digits;
        this.used = used;
        this.open = open;
    }

    /** @param clues a digit for each cell, row by row; 0 is open */
    static Board of(byte[] clues) {
        var board = new Board(new byte[CELLS], new int[27], CELLS);
        for (int cell = 0; cell < CELLS; cell++) {
            if (clues[cell] != 0) board.place(cell, 1 << (clues[cell] - 1));
        }
        return board;
    }

    private static int[] findCells(int unit) {
        return IntStream.range(0, CELLS).filter(cell -> IntStream.of(UNITS_OF[cell]).anyMatch(other -> other == unit)).toArray();
    }

    static int[] cellsOf(int unit) {
        return CELLS_OF[unit];
    }

    Board copy() {
        return new Board(digits.clone(), used.clone(), open);
    }

    byte[] digits() {
        return digits;
    }

    boolean isSolved() {
        return open == 0;
    }

    /** @param bit the digit as a mask */
    void place(int cell, int bit) {
        digits[cell] = (byte) (Integer.numberOfTrailingZeros(bit) + 1);
        for (int unit : UNITS_OF[cell]) used[unit] |= bit;
        open--;
    }

    /** The digits that may go in an open cell. */
    int candidates(int cell) {
        var units = UNITS_OF[cell];
        return ALL_DIGITS & ~(used[units[0]] | used[units[1]] | used[units[2]]);
    }

    /** Places what follows from the rules; false if that leads nowhere. */
    boolean propagate() {
        while (true) {
            int before = open;
            if (!placeNakedSingles() || !placeHiddenSingles()) return false;
            if (open == before) return true;
        }
    }

    private boolean placeNakedSingles() {
        for (int cell = 0; cell < CELLS; cell++) {
            if (digits[cell] != 0) continue;
            int mask = candidates(cell);
            if (mask == 0) return false;
            if (Integer.bitCount(mask) == 1) place(cell, mask);
        }
        return true;
    }

    private boolean placeHiddenSingles() {
        for (int unit = 0; unit < CELLS_OF.length; unit++) {
            var cells = CELLS_OF[unit];
            int once = 0;
            int twice = 0;
            for (int cell : cells) {
                if (digits[cell] != 0) continue;
                int mask = candidates(cell);
                twice |= once & mask;
                once |= mask;
            }
            if ((once | used[unit]) != ALL_DIGITS) return false;
            int hidden = once & ~twice;
            if (hidden == 0) continue;
            for (int cell : cells) {
                if (digits[cell] != 0) continue;
                int mask = candidates(cell) & hidden;
                if (mask == 0) continue;
                if (Integer.bitCount(mask) != 1) return false;
                place(cell, mask);
            }
        }
        return true;
    }

    /** The open cell with the fewest candidates, the first of equals. */
    int tightestCell() {
        int best = -1;
        int fewest = 10;
        for (int cell = 0; cell < CELLS; cell++) {
            if (digits[cell] != 0) continue;
            int count = Integer.bitCount(candidates(cell));
            if (count < fewest) {
                best = cell;
                fewest = count;
            }
        }
        return best;
    }
}
