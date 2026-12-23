use std::collections::HashMap;

use lib::math::cos;
use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

const TOURS: usize = 8;
const STOPS: usize = 250;
const MIN_SCREENS: usize = 300;
const MOVE_LIMIT: u32 = 120;
const LONGEST_RUN: usize = 3;

const METRES_PER_DEGREE: f64 = 111_320.0;
const RADIAN: f64 = 0.017453292519943295;

/// A screen and its place in metres from the first screen of its city.
#[derive(Clone)]
struct Stop {
    id: u32,
    x: i32,
    y: i32,
}

fn to_stops(screens: &[Screen]) -> Vec<Stop> {
    let (lat0, lon0) = (screens[0].lat, screens[0].lon);
    let cos_lat = cos(lat0 * RADIAN);
    let to_stop = |s: &Screen| Stop {
        id: s.id,
        x: ((s.lon - lon0) * METRES_PER_DEGREE * cos_lat + 0.5).floor() as i32,
        y: ((s.lat - lat0) * METRES_PER_DEGREE + 0.5).floor() as i32,
    };
    screens.iter().map(to_stop).collect()
}

fn make_cities() -> Vec<Vec<Stop>> {
    let mut numbers = HashMap::new();
    let mut cities: Vec<Vec<Screen>> = Vec::new();
    for screen in make_pool(20_000, 3) {
        let number = *numbers.entry(screen.city.clone()).or_insert(cities.len());
        if number == cities.len() {
            cities.push(Vec::new());
        }
        cities[number].push(screen);
    }
    cities.iter().filter(|screens| screens.len() >= MIN_SCREENS).map(|screens| to_stops(screens)).collect()
}

fn draw_stops(rng: &mut Rng, city: &[Stop]) -> Vec<Stop> {
    let mut stops = city.to_vec();
    for n in 0..STOPS {
        let other = n + rng.below((stops.len() - n) as u32) as usize;
        stops.swap(n, other);
    }
    stops.truncate(STOPS);
    stops
}

struct Distances {
    size: usize,
    metres: Vec<i32>,
}

impl Distances {
    fn new(stops: &[Stop]) -> Self {
        let mut metres = Vec::with_capacity(stops.len() * stops.len());
        for from in stops {
            for to in stops {
                let dx = f64::from(from.x - to.x);
                let dy = f64::from(from.y - to.y);
                metres.push(((dx * dx + dy * dy).sqrt() + 0.5).floor() as i32);
            }
        }
        Self { size: stops.len(), metres }
    }

    fn between(&self, a: usize, b: usize) -> i32 {
        self.metres[a * self.size + b]
    }
}

fn nearest_neighbour(distances: &Distances) -> Vec<usize> {
    let mut order = vec![0];
    let mut is_visited = vec![false; distances.size];
    is_visited[0] = true;
    let mut at = 0;
    while let Some(nearest) =
        (0..distances.size).filter(|&stop| !is_visited[stop]).min_by_key(|&stop| distances.between(at, stop))
    {
        order.push(nearest);
        is_visited[nearest] = true;
        at = nearest;
    }
    order
}

/// A closed tour, improved step by step.
struct Tour<'a> {
    /// The first stop never moves.
    order: Vec<usize>,
    two_opt_moves: u32,
    or_opt_moves: u32,
    distances: &'a Distances,
}

impl<'a> Tour<'a> {
    fn new(distances: &'a Distances) -> Self {
        Self { order: nearest_neighbour(distances), two_opt_moves: 0, or_opt_moves: 0, distances }
    }

    fn length(&self) -> i32 {
        (0..self.order.len()).map(|i| self.distances.between(self.at(i), self.at(i + 1))).sum()
    }

    fn improve(&mut self) {
        loop {
            let before = self.moves();
            self.two_opt();
            self.or_opt();
            if self.moves() == before || self.moves() == MOVE_LIMIT {
                return;
            }
        }
    }

    fn moves(&self) -> u32 {
        self.two_opt_moves + self.or_opt_moves
    }

    /// The stop at a position; the last is followed by the first.
    fn at(&self, position: usize) -> usize {
        self.order[if position == self.order.len() { 0 } else { position }]
    }

    fn two_opt(&mut self) {
        let distances = self.distances;
        for i in 0..self.order.len() {
            for j in i + 2..self.order.len() {
                if self.moves() == MOVE_LIMIT {
                    return;
                }
                let (a, b) = (self.at(i), self.at(i + 1));
                let (c, d) = (self.at(j), self.at(j + 1));
                let now = distances.between(a, b) + distances.between(c, d);
                if distances.between(a, c) + distances.between(b, d) >= now {
                    continue;
                }
                self.order[i + 1..=j].reverse();
                self.two_opt_moves += 1;
            }
        }
    }

    fn or_opt(&mut self) {
        for length in 1..=LONGEST_RUN {
            for start in 1..=self.order.len() - length {
                if self.moves() == MOVE_LIMIT {
                    return;
                }
                if self.move_run(start, length) {
                    self.or_opt_moves += 1;
                }
            }
        }
    }

    /// Moves the run to where it adds least to the tour, if that is a gain.
    fn move_run(&mut self, start: usize, length: usize) -> bool {
        let distances = self.distances;
        let end = start + length;
        let (before, first) = (self.at(start - 1), self.at(start));
        let (last, after) = (self.at(end - 1), self.at(end));
        let saved =
            distances.between(before, first) + distances.between(last, after) - distances.between(before, after);

        let mut least = saved;
        let mut best = None;
        for i in 0..self.order.len() {
            if (start - 1..end).contains(&i) {
                continue;
            }
            let (from, to) = (self.at(i), self.at(i + 1));
            let leg = distances.between(from, to);
            let added = distances.between(from, first) + distances.between(last, to) - leg;
            if added < least {
                least = added;
                best = Some((i, false));
            }
            let added_turned = distances.between(from, last) + distances.between(first, to) - leg;
            if added_turned < least {
                least = added_turned;
                best = Some((i, true));
            }
        }
        let Some((target, is_turned)) = best else { return false };

        // Turning the run and what it passes over swaps the two, but leaves both backwards.
        let order = &mut self.order;
        if target < start {
            let landing = target + 1;
            order[landing..end].reverse();
            order[landing + length..end].reverse();
            if !is_turned {
                order[landing..landing + length].reverse();
            }
        } else {
            let landing = target + 1 - length;
            order[start..=target].reverse();
            order[start..landing].reverse();
            if !is_turned {
                order[landing..=target].reverse();
            }
        }
        true
    }
}

fn main() {
    let cities = make_cities();

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..TOURS {
            let city = &cities[rng.below(cities.len() as u32) as usize];
            let stops = draw_stops(&mut rng, city);
            let distances = Distances::new(&stops);
            let mut tour = Tour::new(&distances);
            hash.add(tour.length() as u32);
            tour.improve();
            hash.add(tour.two_opt_moves);
            hash.add(tour.or_opt_moves);
            hash.add(tour.length() as u32);
            for &stop in &tour.order {
                hash.add(stops[stop].id);
            }
        }
        hash.value()
    });
}
