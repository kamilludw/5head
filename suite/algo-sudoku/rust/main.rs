use lib::{Hash, Rng, run};

const PUZZLES: usize = 300;
const SOLVES: usize = 1500;
const CELLS: usize = 81;
const ALL_DIGITS: u16 = 0b1_1111_1111;

/// A digit for each cell, row by row; 0 is open.
type Digits = [u8; CELLS];

/// The row, the column and the box of each cell, as units: rows 0-8, columns 9-17, boxes 18-26.
const UNITS_OF: [[usize; 3]; CELLS] = units_of();
/// The cells of each unit, ascending.
const CELLS_OF: [[usize; 9]; 27] = cells_of();

const fn units_of() -> [[usize; 3]; CELLS] {
    let mut units = [[0; 3]; CELLS];
    let mut cell = 0;
    while cell < CELLS {
        let (row, column) = (cell / 9, cell % 9);
        units[cell] = [row, 9 + column, 18 + row / 3 * 3 + column / 3];
        cell += 1;
    }
    units
}

const fn cells_of() -> [[usize; 9]; 27] {
    let mut cells = [[0; 9]; 27];
    let mut cell = 0;
    while cell < CELLS {
        let (row, column) = (cell / 9, cell % 9);
        let [as_row, as_column, as_box] = UNITS_OF[cell];
        cells[as_row][column] = cell;
        cells[as_column][row] = cell;
        cells[as_box][row % 3 * 3 + column % 3] = cell;
        cell += 1;
    }
    cells
}

#[derive(Clone)]
struct Board {
    digits: Digits,
    /// For each unit the digits it has; bit `d - 1` is digit `d`.
    used: [u16; 27],
    open: usize,
}

impl Board {
    fn new(digits: &Digits) -> Self {
        let mut board = Self { digits: [0; CELLS], used: [0; 27], open: CELLS };
        for (cell, &digit) in digits.iter().enumerate() {
            if digit != 0 {
                board.place(cell, 1 << (digit - 1));
            }
        }
        board
    }

    /// `bit` is the digit as a mask.
    fn place(&mut self, cell: usize, bit: u16) {
        self.digits[cell] = bit.trailing_zeros() as u8 + 1;
        for unit in UNITS_OF[cell] {
            self.used[unit] |= bit;
        }
        self.open -= 1;
    }

    /// The digits that may go in an open cell.
    fn candidates(&self, cell: usize) -> u16 {
        let [row, column, in_box] = UNITS_OF[cell];
        ALL_DIGITS & !(self.used[row] | self.used[column] | self.used[in_box])
    }

    /// Places what follows from the rules; false if that leads nowhere.
    fn propagate(&mut self) -> bool {
        loop {
            let before = self.open;
            if !self.place_naked_singles() || !self.place_hidden_singles() {
                return false;
            }
            if self.open == before {
                return true;
            }
        }
    }

    fn place_naked_singles(&mut self) -> bool {
        for cell in 0..CELLS {
            if self.digits[cell] != 0 {
                continue;
            }
            let mask = self.candidates(cell);
            if mask == 0 {
                return false;
            }
            if mask.is_power_of_two() {
                self.place(cell, mask);
            }
        }
        true
    }

    fn place_hidden_singles(&mut self) -> bool {
        for (unit, cells) in CELLS_OF.iter().enumerate() {
            let (mut once, mut twice) = (0, 0);
            for &cell in cells {
                if self.digits[cell] != 0 {
                    continue;
                }
                let mask = self.candidates(cell);
                twice |= once & mask;
                once |= mask;
            }
            if once | self.used[unit] != ALL_DIGITS {
                return false;
            }
            let hidden = once & !twice;
            if hidden == 0 {
                continue;
            }
            for &cell in cells {
                if self.digits[cell] != 0 {
                    continue;
                }
                let mask = self.candidates(cell) & hidden;
                if mask == 0 {
                    continue;
                }
                if !mask.is_power_of_two() {
                    return false;
                }
                self.place(cell, mask);
            }
        }
        true
    }

    /// The open cell with the fewest candidates; the first of equals.
    fn tightest_cell(&self) -> Option<usize> {
        (0..CELLS).filter(|&cell| self.digits[cell] == 0).min_by_key(|&cell| self.candidates(cell).count_ones())
    }
}

/// Looks for solutions until it has `limit` of them.
struct Search {
    limit: usize,
    guesses: u32,
    solutions: Vec<Digits>,
}

impl Search {
    fn new(puzzle: &Digits, limit: usize) -> Self {
        let mut search = Self { limit, guesses: 0, solutions: Vec::new() };
        search.visit(Board::new(puzzle));
        search
    }

    fn visit(&mut self, mut board: Board) {
        if !board.propagate() {
            return;
        }
        let Some(cell) = board.tightest_cell() else {
            self.solutions.push(board.digits);
            return;
        };
        let mut rest = board.candidates(cell);
        while rest != 0 {
            self.guesses += 1;
            let mut next = board.clone();
            next.place(cell, rest.isolate_lowest_one());
            self.visit(next);
            if self.solutions.len() == self.limit {
                return;
            }
            rest &= rest - 1;
        }
    }
}

fn shuffled<T, const N: usize>(rng: &mut Rng, mut items: [T; N]) -> [T; N] {
    for i in (1..N).rev() {
        items.swap(i, rng.below(i as u32 + 1) as usize);
    }
    items
}

fn make_puzzle(rng: &mut Rng) -> Digits {
    let mut seeds = [0; CELLS];
    for unit in [18, 22, 26] {
        let digits = shuffled(rng, [1, 2, 3, 4, 5, 6, 7, 8, 9]);
        for (cell, digit) in CELLS_OF[unit].into_iter().zip(digits) {
            seeds[cell] = digit;
        }
    }
    let mut puzzle = Search::new(&seeds, 1).solutions[0];
    let cells: [usize; CELLS] = std::array::from_fn(|cell| cell);
    for cell in shuffled(rng, cells) {
        let digit = puzzle[cell];
        puzzle[cell] = 0;
        if Search::new(&puzzle, 2).solutions.len() == 2 {
            puzzle[cell] = digit;
        }
    }
    puzzle
}

/// An order of the rows, or columns, that keeps those of a box together.
fn draw_order(rng: &mut Rng) -> Vec<usize> {
    let mut order = Vec::new();
    for band in shuffled(rng, [0, 1, 2]) {
        order.extend(shuffled(rng, [0, 1, 2]).map(|line| band * 3 + line));
    }
    order
}

/// The same puzzle to a mathematician, another one to the solver.
fn disguise(rng: &mut Rng, puzzle: &Digits) -> Digits {
    let is_transposed = rng.below(2) == 1;
    let rows = draw_order(rng);
    let columns = draw_order(rng);
    let digits = shuffled(rng, [1, 2, 3, 4, 5, 6, 7, 8, 9]);
    std::array::from_fn(|cell| {
        let (row, column) = (rows[cell / 9], columns[cell % 9]);
        let digit = puzzle[if is_transposed { column * 9 + row } else { row * 9 + column }];
        if digit == 0 { 0 } else { digits[digit as usize - 1] }
    })
}

fn main() {
    let mut setup_rng = Rng::new(1);
    let puzzles: Vec<Digits> = (0..PUZZLES).map(|_| make_puzzle(&mut setup_rng)).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..SOLVES {
            let puzzle = &puzzles[rng.below(PUZZLES as u32) as usize];
            let search = Search::new(&disguise(&mut rng, puzzle), 2);
            hash.add(search.guesses);
            hash.add(search.solutions.len() as u32);
            for digit in search.solutions[0] {
                hash.add(u32::from(digit));
            }
        }
        hash.value()
    });
}
