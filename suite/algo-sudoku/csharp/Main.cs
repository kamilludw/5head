using FiveHead;

const int PuzzleCount = 300;
const int Solves = 1500;

var setupRng = new Rng(1);
var puzzles = Enumerable.Range(0, PuzzleCount).Select(_ => Puzzle.Make(setupRng)).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < Solves; n++)
    {
        var puzzle = puzzles[rng.Below(PuzzleCount)];
        var search = new Search(Puzzle.Disguise(rng, puzzle), 2);
        hash.AddInt(search.Guesses);
        hash.AddInt(search.Solutions.Count);
        foreach (var digit in search.Solutions[0]) hash.AddInt(digit);
    }
    return hash.Value;
});

/// <summary>Cells 0 to 80, row by row, and units: rows 0-8, columns 9-17, boxes 18-26.</summary>
internal static class Layout
{
    public const int Cells = 81;
    public const int Units = 27;

    public static readonly (int Row, int Column, int Box)[] UnitsOf =
        [.. Enumerable.Range(0, Cells).Select(cell => (cell / 9, 9 + cell % 9, 18 + cell / 27 * 3 + cell % 9 / 3))];

    /// <summary>Ascending.</summary>
    public static readonly int[][] CellsOf =
        [.. Enumerable.Range(0, Units).Select(unit => Enumerable.Range(0, Cells).Where(cell => IsIn(cell, unit)).ToArray())];

    private static bool IsIn(int cell, int unit)
    {
        var (row, column, box) = UnitsOf[cell];
        return unit == row || unit == column || unit == box;
    }
}

internal sealed class Board
{
    private const int AllDigits = 0b1_1111_1111;

    private readonly byte[] digits;
    /// <summary>For each unit the digits it has; bit <c>d - 1</c> is digit d.</summary>
    private readonly int[] used;

    /// <param name="clues">A digit for each cell; 0 is open.</param>
    public Board(byte[] clues)
    {
        digits = new byte[Layout.Cells];
        used = new int[Layout.Units];
        Open = Layout.Cells;
        for (var cell = 0; cell < clues.Length; cell++)
        {
            if (clues[cell] != 0) Place(cell, 1 << (clues[cell] - 1));
        }
    }

    public Board(Board other)
    {
        digits = other.digits[..];
        used = other.used[..];
        Open = other.Open;
    }

    public byte[] Digits => digits;

    public int Open { get; private set; }

    /// <param name="cell">An open cell.</param>
    /// <param name="bit">The digit as a mask.</param>
    public void Place(int cell, int bit)
    {
        digits[cell] = (byte)(int.TrailingZeroCount(bit) + 1);
        var (row, column, box) = Layout.UnitsOf[cell];
        used[row] |= bit;
        used[column] |= bit;
        used[box] |= bit;
        Open--;
    }

    /// <summary>The digits that may go in an open cell.</summary>
    public int Candidates(int cell)
    {
        var (row, column, box) = Layout.UnitsOf[cell];
        return AllDigits & ~(used[row] | used[column] | used[box]);
    }

    /// <summary>Places what follows from the rules; false if that leads nowhere.</summary>
    public bool Propagate()
    {
        while (true)
        {
            var before = Open;
            if (!PlaceNakedSingles() || !PlaceHiddenSingles()) return false;
            if (Open == before) return true;
        }
    }

    private bool PlaceNakedSingles()
    {
        for (var cell = 0; cell < Layout.Cells; cell++)
        {
            if (digits[cell] != 0) continue;
            var mask = Candidates(cell);
            if (mask == 0) return false;
            if (int.IsPow2(mask)) Place(cell, mask);
        }
        return true;
    }

    private bool PlaceHiddenSingles()
    {
        for (var unit = 0; unit < Layout.Units; unit++)
        {
            var cells = Layout.CellsOf[unit];
            var (once, twice) = (0, 0);
            foreach (var cell in cells)
            {
                if (digits[cell] != 0) continue;
                var mask = Candidates(cell);
                twice |= once & mask;
                once |= mask;
            }
            if ((once | used[unit]) != AllDigits) return false;
            var hidden = once & ~twice;
            if (hidden == 0) continue;
            foreach (var cell in cells)
            {
                if (digits[cell] != 0) continue;
                var mask = Candidates(cell) & hidden;
                if (mask == 0) continue;
                if (!int.IsPow2(mask)) return false;
                Place(cell, mask);
            }
        }
        return true;
    }

    /// <summary>The open cell with the fewest candidates, the first of equals.</summary>
    public int TightestCell()
    {
        var (best, fewest) = (-1, 10);
        for (var cell = 0; cell < Layout.Cells; cell++)
        {
            if (digits[cell] != 0) continue;
            var count = int.PopCount(Candidates(cell));
            if (count < fewest) (best, fewest) = (cell, count);
        }
        return best;
    }
}

/// <summary>Looks for solutions until it has as many as the limit says.</summary>
internal sealed class Search
{
    private readonly int limit;
    private readonly List<byte[]> solutions = [];

    public Search(byte[] puzzle, int limit)
    {
        this.limit = limit;
        Visit(new Board(puzzle));
    }

    /// <summary>How many boards were copied.</summary>
    public int Guesses { get; private set; }

    public IReadOnlyList<byte[]> Solutions => solutions;

    private void Visit(Board board)
    {
        if (!board.Propagate()) return;
        if (board.Open == 0)
        {
            solutions.Add(board.Digits);
            return;
        }
        var cell = board.TightestCell();
        for (var rest = board.Candidates(cell); rest != 0; rest &= rest - 1)
        {
            Guesses++;
            var next = new Board(board);
            next.Place(cell, rest & -rest);
            Visit(next);
            if (solutions.Count == limit) return;
        }
    }
}

internal static class Puzzle
{
    public static byte[] Make(Rng rng)
    {
        var seeds = new byte[Layout.Cells];
        foreach (var unit in (ReadOnlySpan<int>)[18, 22, 26])
        {
            foreach (var (cell, digit) in Layout.CellsOf[unit].Zip(ShuffledDigits(rng))) seeds[cell] = digit;
        }
        var puzzle = new Search(seeds, 1).Solutions[0];
        foreach (var cell in Shuffled(rng, [.. Enumerable.Range(0, Layout.Cells)]))
        {
            var digit = puzzle[cell];
            puzzle[cell] = 0;
            if (new Search(puzzle, 2).Solutions.Count == 2) puzzle[cell] = digit;
        }
        return puzzle;
    }

    /// <summary>The same puzzle to a mathematician, another one to the solver.</summary>
    public static byte[] Disguise(Rng rng, byte[] puzzle)
    {
        var isTransposed = rng.Below(2) == 1;
        var rows = DrawOrder(rng);
        var columns = DrawOrder(rng);
        var digits = ShuffledDigits(rng);
        var disguised = new byte[Layout.Cells];
        for (var cell = 0; cell < disguised.Length; cell++)
        {
            var (row, column) = (rows[cell / 9], columns[cell % 9]);
            var digit = puzzle[isTransposed ? column * 9 + row : row * 9 + column];
            if (digit != 0) disguised[cell] = digits[digit - 1];
        }
        return disguised;
    }

    /// <summary>An order of the rows, or columns, that keeps those of a box together.</summary>
    private static List<int> DrawOrder(Rng rng)
    {
        var order = new List<int>(9);
        foreach (var band in Shuffled(rng, [0, 1, 2]))
        {
            foreach (var line in Shuffled(rng, [0, 1, 2])) order.Add(band * 3 + line);
        }
        return order;
    }

    private static byte[] ShuffledDigits(Rng rng) => Shuffled<byte>(rng, [1, 2, 3, 4, 5, 6, 7, 8, 9]);

    private static T[] Shuffled<T>(Rng rng, T[] items)
    {
        for (var i = items.Length - 1; i > 0; i--)
        {
            var other = rng.Below(i + 1);
            (items[i], items[other]) = (items[other], items[i]);
        }
        return items;
    }
}
