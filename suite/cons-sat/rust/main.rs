use std::cmp::Reverse;
use std::mem;

use lib::{Hash, Rng, run};

const RANDOM_FORMULAS: usize = 8;
const RANDOM_VARIABLES: usize = 110;
const RANDOM_CLAUSES: usize = 468;
const COLOURINGS: usize = 10;
const SCREENS: usize = 120;
const CREATIVES: usize = 3;
const PAIRS_IN_SIGHT: usize = 276;
const PIGEONS: usize = 8;
const HOLES: usize = 7;
const DECISION_LIMIT: u32 = 20_000;

/// `2 * v` says that variable `v` is true, `2 * v + 1` that it is false.
type Literal = usize;
type Clause = Vec<Literal>;

struct Formula {
    variables: usize,
    clauses: Vec<Clause>,
}

fn is_true(variable: usize) -> Literal {
    2 * variable
}

fn is_false(variable: usize) -> Literal {
    2 * variable + 1
}

fn negate(literal: Literal) -> Literal {
    literal ^ 1
}

fn draw_index(rng: &mut Rng, n: usize) -> usize {
    rng.below(n as u32) as usize
}

impl Formula {
    fn draw_random(rng: &mut Rng) -> Self {
        let clauses = (0..RANDOM_CLAUSES)
            .map(|_| {
                let mut clause = Vec::with_capacity(3);
                while clause.len() < 3 {
                    let variable = draw_index(rng, RANDOM_VARIABLES);
                    if clause.iter().any(|literal| literal >> 1 == variable) {
                        continue;
                    }
                    clause.push(if rng.below(2) == 0 { is_true(variable) } else { is_false(variable) });
                }
                clause
            })
            .collect();
        Self { variables: RANDOM_VARIABLES, clauses }
    }

    /// Screens in sight of each other must not show the same creative.
    fn draw_colouring(rng: &mut Rng) -> Self {
        let shows = |screen: usize, creative: usize| CREATIVES * screen + creative;
        let mut clauses = vec![vec![is_true(shows(0, 0))]];
        for screen in 0..SCREENS {
            clauses.push((0..CREATIVES).map(|creative| is_true(shows(screen, creative))).collect());
        }
        for _ in 0..PAIRS_IN_SIGHT {
            let a = draw_index(rng, SCREENS);
            let b = (a + 1 + draw_index(rng, SCREENS - 1)) % SCREENS;
            for creative in 0..CREATIVES {
                clauses.push(vec![is_false(shows(a, creative)), is_false(shows(b, creative))]);
            }
        }
        Self { variables: SCREENS * CREATIVES, clauses }
    }

    /// One creative more than there are slots; no two may share one.
    fn draw_pigeonhole(rng: &mut Rng) -> Self {
        let mut variables: Vec<usize> = (0..PIGEONS * HOLES).collect();
        for k in (1..variables.len()).rev() {
            variables.swap(k, draw_index(rng, k + 1));
        }
        let takes = |pigeon: usize, hole: usize| variables[HOLES * pigeon + hole];
        let mut clauses: Vec<Clause> =
            (0..PIGEONS).map(|pigeon| (0..HOLES).map(|hole| is_true(takes(pigeon, hole))).collect()).collect();
        for hole in 0..HOLES {
            for a in 0..PIGEONS {
                for b in a + 1..PIGEONS {
                    clauses.push(vec![is_false(takes(a, hole)), is_false(takes(b, hole))]);
                }
            }
        }
        Self { variables: variables.len(), clauses }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Outcome {
    Holds,
    CannotHold,
    GaveUp,
}

/// What became of a clause when one of its watched literals turned false.
#[derive(PartialEq)]
enum Visit {
    Moved,
    Kept,
    Conflict,
}

struct Decision {
    /// The length of the trail before it.
    mark: usize,
    /// Whether the other value has failed already.
    turned: bool,
}

struct Solver {
    decisions: u32,
    propagated: u32,
    conflicts: u32,
    /// Per literal; `None` while it is not set.
    values: Vec<Option<bool>>,
    clauses: Vec<Clause>,
    /// Per literal, the clauses that have it in one of their first two places.
    watches: Vec<Vec<usize>>,
    /// The literals set, in order.
    trail: Vec<Literal>,
    /// How much of the trail has been propagated.
    done: usize,
    open: Vec<Decision>,
    /// The literal to try first for each variable, in the order in which they are decided.
    preferences: Vec<Literal>,
}

impl Solver {
    fn new(formula: &Formula) -> Self {
        let mut watches = vec![Vec::new(); 2 * formula.variables];
        let mut points = vec![0; 2 * formula.variables];
        for (c, clause) in formula.clauses.iter().enumerate() {
            for &literal in clause {
                points[literal] += 64 >> clause.len();
            }
            if let [first, second, ..] = clause[..] {
                watches[first].push(c);
                watches[second].push(c);
            }
        }
        let prefer = |v: usize| if points[is_true(v)] >= points[is_false(v)] { is_true(v) } else { is_false(v) };
        let mut preferences: Vec<Literal> = (0..formula.variables).map(prefer).collect();
        preferences.sort_unstable_by_key(|&literal| (Reverse(points[literal] + points[negate(literal)]), literal));
        Self {
            decisions: 0,
            propagated: 0,
            conflicts: 0,
            values: vec![None; 2 * formula.variables],
            clauses: formula.clauses.clone(),
            watches,
            trail: Vec::new(),
            done: 0,
            open: Vec::new(),
            preferences,
        }
    }

    fn solve(&mut self) -> Outcome {
        for c in 0..self.clauses.len() {
            let [literal] = self.clauses[c][..] else { continue };
            match self.values[literal] {
                Some(true) => {}
                Some(false) => return Outcome::CannotHold,
                None => self.set(literal),
            }
        }
        loop {
            while !self.propagate() {
                self.conflicts += 1;
                if !self.turn_last_decision() {
                    return Outcome::CannotHold;
                }
            }
            let next = self.preferences.iter().copied().find(|&literal| self.values[literal].is_none());
            let Some(next) = next else { return Outcome::Holds };
            if self.decisions == DECISION_LIMIT {
                return Outcome::GaveUp;
            }
            self.decisions += 1;
            self.open.push(Decision { mark: self.trail.len(), turned: false });
            self.set(next);
        }
    }

    fn set(&mut self, literal: Literal) {
        self.values[literal] = Some(true);
        self.values[negate(literal)] = Some(false);
        self.trail.push(literal);
    }

    /// Sets all that follows from the trail; false on a conflict.
    fn propagate(&mut self) -> bool {
        while self.done < self.trail.len() {
            let false_literal = negate(self.trail[self.done]);
            self.done += 1;
            // Nothing joins this list on the way: a clause only moves to a literal that is not false.
            let mut watchers = mem::take(&mut self.watches[false_literal]);
            let mut conflict = false;
            watchers.retain(|&c| {
                let visit = if conflict { Visit::Kept } else { self.visit(c, false_literal) };
                conflict |= visit == Visit::Conflict;
                visit != Visit::Moved
            });
            self.watches[false_literal] = watchers;
            if conflict {
                return false;
            }
        }
        true
    }

    fn visit(&mut self, c: usize, false_literal: Literal) -> Visit {
        let clause = &mut self.clauses[c];
        if clause[0] == false_literal {
            clause.swap(0, 1);
        }
        let first = clause[0];
        if self.values[first] == Some(true) {
            return Visit::Kept;
        }
        for k in 2..clause.len() {
            let literal = clause[k];
            if self.values[literal] == Some(false) {
                continue;
            }
            clause.swap(1, k);
            self.watches[literal].push(c);
            return Visit::Moved;
        }
        if self.values[first] == Some(false) {
            return Visit::Conflict;
        }
        self.propagated += 1;
        self.set(first);
        Visit::Kept
    }

    /// Goes back to the last decision with a value left to try, and tries it; false if there is none.
    fn turn_last_decision(&mut self) -> bool {
        while let Some(Decision { mark, turned }) = self.open.pop() {
            let decided = self.trail[mark];
            for literal in self.trail.drain(mark..) {
                self.values[literal] = None;
                self.values[negate(literal)] = None;
            }
            self.done = mark;
            if turned {
                continue;
            }
            self.open.push(Decision { mark, turned: true });
            self.set(negate(decided));
            return true;
        }
        false
    }
}

fn hash_solution(hash: &mut Hash, formula: &Formula) {
    let mut solver = Solver::new(formula);
    let outcome = solver.solve();
    hash.add(outcome as u32);
    for count in [solver.decisions, solver.propagated, solver.conflicts] {
        hash.add(count);
    }
    if outcome != Outcome::Holds {
        return;
    }
    let holds = |literal: &Literal| solver.values[*literal] == Some(true);
    let satisfied = formula.clauses.iter().filter(|clause| clause.iter().any(holds)).count();
    hash.add(satisfied as u32);
    for v in 0..formula.variables {
        hash.add(u32::from(holds(&is_true(v))));
    }
}

fn main() {
    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..RANDOM_FORMULAS {
            hash_solution(&mut hash, &Formula::draw_random(&mut rng));
        }
        for _ in 0..COLOURINGS {
            hash_solution(&mut hash, &Formula::draw_colouring(&mut rng));
        }
        hash_solution(&mut hash, &Formula::draw_pigeonhole(&mut rng));
        hash.value()
    });
}
