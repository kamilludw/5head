import java.util.ArrayList;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int PUZZLES = 300;
static final int SOLVES = 1500;

/** The numbers from {@code first} up to {@code end}. */
static int[] drawShuffled(Rng rng, int first, int end) {
    var items = IntStream.range(first, end).toArray();
    for (int i = items.length - 1; i > 0; i--) {
        int other = rng.below(i + 1);
        int item = items[i];
        items[i] = items[other];
        items[other] = item;
    }
    return items;
}

static byte[] makePuzzle(Rng rng) {
    var seeds = new byte[Board.CELLS];
    for (int unit : new int[] {18, 22, 26}) {
        var digits = drawShuffled(rng, 1, 10);
        var cells = Board.cellsOf(unit);
        for (int n = 0; n < cells.length; n++) seeds[cells[n]] = (byte) digits[n];
    }
    var puzzle = new Search(seeds, 1).solutions().getFirst();
    for (int cell : drawShuffled(rng, 0, Board.CELLS)) {
        byte digit = puzzle[cell];
        puzzle[cell] = 0;
        if (new Search(puzzle, 2).solutions().size() == 2) puzzle[cell] = digit;
    }
    return puzzle;
}

/** An order of the rows, or columns, that keeps those of a box together. */
static int[] drawOrder(Rng rng) {
    var order = new int[9];
    int size = 0;
    for (int band : drawShuffled(rng, 0, 3)) {
        for (int line : drawShuffled(rng, 0, 3)) order[size++] = band * 3 + line;
    }
    return order;
}

/** The same puzzle to a mathematician, another one to the solver. */
static byte[] disguise(Rng rng, byte[] puzzle) {
    boolean isTransposed = rng.below(2) == 1;
    var rows = drawOrder(rng);
    var columns = drawOrder(rng);
    var digits = drawShuffled(rng, 1, 10);
    var disguised = new byte[Board.CELLS];
    for (int cell = 0; cell < disguised.length; cell++) {
        int row = rows[cell / 9];
        int column = columns[cell % 9];
        int digit = puzzle[isTransposed ? column * 9 + row : row * 9 + column];
        if (digit != 0) disguised[cell] = (byte) digits[digit - 1];
    }
    return disguised;
}

void main(String[] args) {
    var setupRng = new Rng(1);
    var puzzles = new ArrayList<byte[]>();
    for (int n = 0; n < PUZZLES; n++) puzzles.add(makePuzzle(setupRng));

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < SOLVES; n++) {
            var puzzle = puzzles.get(rng.below(PUZZLES));
            var search = new Search(disguise(rng, puzzle), 2);
            hash.add(search.guesses());
            hash.add(search.solutions().size());
            for (byte digit : search.solutions().getFirst()) hash.add(digit);
        }
        return hash.value();
    });
}
