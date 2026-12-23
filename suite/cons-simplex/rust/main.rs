use std::mem;

use lib::{Hash, Rng, run};

const PROGRAMMES: usize = 36;
const CAMPAIGNS: usize = 10;
const SCREENS: usize = 24;
/// The first screens are at stations.
const STATIONS: usize = 8;
const PIVOT_LIMIT: u32 = 5_000;
/// What is nearer to 0 than this counts as 0.
const EPSILON: f64 = 1e-9;
const INFEASIBLE_ABOVE: f64 = 1e-7;

#[derive(Clone, Copy, PartialEq)]
enum Relation {
    AtMost,
    AtLeast,
    Equal,
}

/// A sum of variables times coefficients, compared with a limit of at least 0.
struct Constraint {
    coefficients: Vec<f64>,
    relation: Relation,
    limit: f64,
}

/// Maximise the objective over variables of at least 0.
struct Programme {
    objective: Vec<f64>,
    constraints: Vec<Constraint>,
}

struct Pair {
    campaign: usize,
    screen: usize,
    attention: f64,
    price: f64,
}

struct Campaign {
    goal: f64,
    station_share: f64,
    budget_factor: f64,
}

impl Programme {
    fn draw(rng: &mut Rng) -> Self {
        let capacities: Vec<f64> = (0..SCREENS).map(|_| 20.0 + 60.0 * rng.float()).collect();
        let mut campaigns = Vec::new();
        let mut pairs = Vec::new();
        for campaign in 0..CAMPAIGNS {
            let goal = 30.0 + 90.0 * rng.float();
            let station_share = 0.1 + 0.3 * rng.float();
            let budget_factor = 0.8 + 0.3 * rng.float();
            campaigns.push(Campaign { goal, station_share, budget_factor });
            for screen in 0..SCREENS {
                if rng.below(100) >= 45 {
                    continue;
                }
                let attention = 1.0 + 9.0 * rng.float();
                let price = 2.0 + 8.0 * rng.float();
                pairs.push(Pair { campaign, screen, attention, price });
            }
        }

        let sum_over = |coefficient: &dyn Fn(&Pair) -> f64| -> Vec<f64> { pairs.iter().map(coefficient).collect() };
        let mut constraints = Vec::new();
        for (s, &limit) in capacities.iter().enumerate() {
            let coefficients = sum_over(&|pair| f64::from(pair.screen == s));
            constraints.push(Constraint { coefficients, relation: Relation::AtMost, limit });
        }
        for (c, &Campaign { goal, station_share, budget_factor }) in campaigns.iter().enumerate() {
            let own = pairs.iter().filter(|pair| pair.campaign == c);
            let price_sum = own.clone().fold(0.0, |sum, pair| sum + pair.price);
            constraints.push(Constraint {
                coefficients: sum_over(&|pair| f64::from(pair.campaign == c)),
                relation: Relation::Equal,
                limit: goal,
            });
            constraints.push(Constraint {
                coefficients: sum_over(&|pair| f64::from(pair.campaign == c && pair.screen < STATIONS)),
                relation: Relation::AtLeast,
                limit: station_share * goal,
            });
            constraints.push(Constraint {
                coefficients: sum_over(&|pair| if pair.campaign == c { pair.price } else { 0.0 }),
                relation: Relation::AtMost,
                limit: budget_factor * goal * price_sum / own.count().max(1) as f64,
            });
        }
        Self { objective: sum_over(&|pair| pair.attention), constraints }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Outcome {
    Optimal,
    Infeasible,
    Unbounded,
    GaveUp,
}

/// Column 0 holds the limits, then come the variables, the slacks and the artificials.
struct Tableau<'a> {
    pivots: u32,
    /// What the objective gains per unit of each column; column 0 is minus its value.
    gains: Vec<f64>,
    rows: Vec<Vec<f64>>,
    /// The column of the basic variable of each row.
    basis: Vec<usize>,
    objective: &'a [f64],
    first_artificial: usize,
    width: usize,
}

impl<'a> Tableau<'a> {
    fn new(Programme { objective, constraints }: &'a Programme) -> Self {
        let slacks = constraints.iter().filter(|constraint| constraint.relation != Relation::Equal).count();
        let artificials = constraints.iter().filter(|constraint| constraint.relation != Relation::AtMost).count();
        let first_artificial = 1 + objective.len() + slacks;
        let width = first_artificial + artificials;
        let mut slack = 1 + objective.len();
        let mut artificial = first_artificial;
        let mut basis = Vec::new();
        let mut rows = Vec::new();
        for Constraint { coefficients, relation, limit } in constraints {
            let mut row = vec![0.0; width];
            row[0] = *limit;
            row[1..=coefficients.len()].copy_from_slice(coefficients);
            if *relation == Relation::AtMost {
                basis.push(slack);
            } else {
                basis.push(artificial);
                row[artificial] = 1.0;
                artificial += 1;
            }
            if *relation != Relation::Equal {
                row[slack] = if *relation == Relation::AtMost { 1.0 } else { -1.0 };
                slack += 1;
            }
            rows.push(row);
        }
        Self { pivots: 0, gains: Vec::new(), rows, basis, objective, first_artificial, width }
    }

    fn solve(&mut self) -> Outcome {
        let mut shortfall = vec![0.0; self.width];
        shortfall[self.first_artificial..].fill(-1.0);
        let feasible = self.maximise(&shortfall);
        if feasible != Outcome::Optimal {
            return feasible;
        }
        if self.gains[0] > INFEASIBLE_ABOVE {
            return Outcome::Infeasible;
        }
        self.drop_artificials();
        let mut costs = vec![0.0; self.width];
        costs[1..=self.objective.len()].copy_from_slice(self.objective);
        self.maximise(&costs)
    }

    /// The value of each variable of the programme.
    fn solution(&self) -> Vec<f64> {
        let mut values = vec![0.0; self.objective.len()];
        for (row, &column) in self.rows.iter().zip(&self.basis) {
            if column <= values.len() {
                values[column - 1] = row[0];
            }
        }
        values
    }

    fn maximise(&mut self, costs: &[f64]) -> Outcome {
        self.gains = costs[..self.rows[0].len()].to_vec();
        for (row, &column) in self.rows.iter().zip(&self.basis) {
            subtract_multiple(&mut self.gains, costs[column], row);
        }
        loop {
            let Some(entering) = (1..self.gains.len()).find(|&column| self.gains[column] > EPSILON) else {
                return Outcome::Optimal;
            };
            let Some(leaving) = self.leaving_row(entering) else { return Outcome::Unbounded };
            if self.pivots == PIVOT_LIMIT {
                return Outcome::GaveUp;
            }
            self.pivot(leaving, entering);
        }
    }

    fn leaving_row(&self, entering: usize) -> Option<usize> {
        let mut leaving = None;
        let mut smallest = f64::INFINITY;
        for (r, row) in self.rows.iter().enumerate() {
            if row[entering] <= EPSILON {
                continue;
            }
            let ratio = row[0] / row[entering];
            let wins_tie = |best: usize| ratio == smallest && self.basis[r] < self.basis[best];
            if ratio < smallest || leaving.is_some_and(wins_tie) {
                leaving = Some(r);
                smallest = ratio;
            }
        }
        leaving
    }

    fn pivot(&mut self, r: usize, column: usize) {
        let mut pivot_row = mem::take(&mut self.rows[r]);
        let element = pivot_row[column];
        for value in &mut pivot_row {
            *value /= element;
        }
        for (other, row) in self.rows.iter_mut().enumerate() {
            if other != r {
                let factor = row[column];
                subtract_multiple(row, factor, &pivot_row);
            }
        }
        let gain = self.gains[column];
        subtract_multiple(&mut self.gains, gain, &pivot_row);
        self.rows[r] = pivot_row;
        self.basis[r] = column;
        self.pivots += 1;
    }

    fn drop_artificials(&mut self) {
        for r in 0..self.rows.len() {
            if self.basis[r] < self.first_artificial {
                continue;
            }
            if let Some(column) = (1..self.first_artificial).find(|&column| self.rows[r][column].abs() > EPSILON) {
                self.pivot(r, column);
            }
        }
        for row in &mut self.rows {
            row.truncate(self.first_artificial);
        }
    }
}

fn subtract_multiple(row: &mut [f64], factor: f64, other: &[f64]) {
    if factor == 0.0 {
        return;
    }
    for (value, other) in row.iter_mut().zip(other) {
        *value -= factor * other;
    }
}

fn add_rounded(hash: &mut Hash, x: f64) {
    hash.add_int((x * 1e6 + 0.5).floor() as i64);
}

fn hash_result(hash: &mut Hash, programme: &Programme) {
    let mut tableau = Tableau::new(programme);
    let outcome = tableau.solve();
    hash.add(outcome as u32);
    hash.add(tableau.pivots);
    if outcome == Outcome::Infeasible {
        add_rounded(hash, tableau.gains[0]);
    }
    if outcome != Outcome::Optimal {
        return;
    }
    add_rounded(hash, -tableau.gains[0]);
    for value in tableau.solution() {
        add_rounded(hash, value);
    }
    // The rows of the screens come first, so their slacks do too.
    for gain in &tableau.gains[1 + programme.objective.len()..][..SCREENS] {
        add_rounded(hash, -gain);
    }
}

fn main() {
    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..PROGRAMMES {
            hash_result(&mut hash, &Programme::draw(&mut rng));
        }
        hash.value()
    });
}
