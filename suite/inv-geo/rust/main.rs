use lib::math::{cos, sin};
use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

const POOL_SIZE: u32 = 100_000;
const SEARCHES: usize = 4000;

const MIN_LAT: f64 = 36.0;
const MIN_LON: f64 = -10.0;
const CELL_DEGREES: f64 = 0.05;
const ROWS: i32 = 600;
const COLUMNS: i32 = 800;

const EARTH_KM: f64 = 6371.0088;
const RADIAN: f64 = 0.017453292519943295;

struct Vector {
    x: f64,
    y: f64,
    z: f64,
}

struct Point {
    position: Vector,
    id: u32,
    lat: f64,
    lon: f64,
    floor_cents: u32,
    impressions: u32,
}

struct Centre {
    position: Vector,
    row: i32,
    column: i32,
    cos_lat: f64,
}

struct Hit<'a> {
    point: &'a Point,
    distance: f64,
}

impl Vector {
    fn new(lat: f64, lon: f64) -> Self {
        let cos_lat = cos(lat * RADIAN);
        Self { x: cos_lat * cos(lon * RADIAN), y: cos_lat * sin(lon * RADIAN), z: sin(lat * RADIAN) }
    }

    /// The squared chord; all distances here are, until they are shown.
    fn distance_to(&self, other: &Self) -> f64 {
        let dx = self.x - other.x;
        let dy = self.y - other.y;
        let dz = self.z - other.z;
        dx * dx + dy * dy + dz * dz
    }
}

impl Point {
    fn new(s: &Screen) -> Self {
        Self {
            position: Vector::new(s.lat, s.lon),
            id: s.id,
            lat: s.lat,
            lon: s.lon,
            floor_cents: s.floor_cents,
            impressions: s.weekly_impressions,
        }
    }
}

fn row_of(lat: f64) -> i32 {
    ((lat - MIN_LAT) / CELL_DEGREES).floor() as i32
}

fn column_of(lon: f64) -> i32 {
    ((lon - MIN_LON) / CELL_DEGREES).floor() as i32
}

fn from_km(km: f64) -> f64 {
    let chord = 2.0 * sin(km / (2.0 * EARTH_KM));
    chord * chord
}

fn to_km(distance: f64) -> f64 {
    let half = distance.sqrt() / 2.0;
    let square = half * half;
    2.0 * EARTH_KM * half * (1.0 + square * (1.0 / 6.0 + square * (3.0 / 40.0)))
}

impl Centre {
    fn new(lat: f64, lon: f64) -> Self {
        Self { position: Vector::new(lat, lon), row: row_of(lat), column: column_of(lon), cos_lat: cos(lat * RADIAN) }
    }

    fn draw(rng: &mut Rng, points: &[Point]) -> Self {
        if rng.below(8) == 0 {
            let lat = MIN_LAT + rng.float() * 30.0;
            return Self::new(lat, MIN_LON + rng.float() * 40.0);
        }
        let near = &points[rng.below(POOL_SIZE) as usize];
        let lat = near.lat + (rng.float() - 0.5) * 0.1;
        Self::new(lat, near.lon + (rng.float() - 0.5) * 0.1)
    }

    /// The least distance of any point in this ring or a later one.
    fn ring_distance(&self, ring: i32) -> f64 {
        if ring < 2 {
            return 0.0;
        }
        let chord = self.cos_lat * sin(f64::from(ring - 1) * CELL_DEGREES * RADIAN);
        chord * chord
    }
}

struct Grid<'a> {
    /// Cell `c` holds `points[starts[c]..starts[c + 1]]`.
    starts: Vec<u32>,
    points: Vec<&'a Point>,
}

impl<'a> Grid<'a> {
    fn new(points: Vec<&'a Point>) -> Self {
        let mut starts = vec![0; (ROWS * COLUMNS) as usize + 1];
        let cells: Vec<usize> = points.iter().map(|p| (row_of(p.lat) * COLUMNS + column_of(p.lon)) as usize).collect();
        for &cell in &cells {
            starts[cell] += 1;
        }
        // Counts become ends; filling from the back then turns the ends into starts.
        let mut end = 0;
        for start in &mut starts {
            end += *start;
            *start = end;
        }
        let mut sorted = points.clone();
        for (&point, &cell) in points.iter().zip(&cells).rev() {
            starts[cell] -= 1;
            sorted[starts[cell] as usize] = point;
        }
        Self { starts, points: sorted }
    }

    fn within(&self, centre: &Centre, km: f64) -> Vec<Hit<'a>> {
        let limit = from_km(km);
        let mut hits = Vec::new();
        for ring in (0..COLUMNS).take_while(|&ring| centre.ring_distance(ring) <= limit) {
            self.visit_ring(centre, ring, |point| {
                let distance = centre.position.distance_to(&point.position);
                if distance <= limit {
                    hits.push(Hit { point, distance });
                }
            });
        }
        hits
    }

    /// The nearest first.
    fn nearest(&self, centre: &Centre, k: usize) -> Vec<Hit<'a>> {
        let mut hits: Vec<Hit> = Vec::new();
        for ring in 0..COLUMNS {
            if centre.ring_distance(ring) > limit(&hits, k) {
                break;
            }
            self.visit_ring(centre, ring, |point| {
                let distance = centre.position.distance_to(&point.position);
                if distance <= limit(&hits, k) {
                    insert(&mut hits, Hit { point, distance }, k);
                }
            });
        }
        hits
    }

    fn visit_ring(&self, centre: &Centre, ring: i32, mut visit: impl FnMut(&'a Point)) {
        let (top, bottom) = (centre.row - ring, centre.row + ring);
        let (left, right) = (centre.column - ring, centre.column + ring);
        for row in top.max(0)..=bottom.min(ROWS - 1) {
            if row == top || row == bottom {
                self.visit_cells(row, left.max(0), right.min(COLUMNS - 1), &mut visit);
                continue;
            }
            if left >= 0 {
                self.visit_cells(row, left, left, &mut visit);
            }
            if right < COLUMNS {
                self.visit_cells(row, right, right, &mut visit);
            }
        }
    }

    fn visit_cells(&self, row: i32, first: i32, last: i32, mut visit: impl FnMut(&'a Point)) {
        let from = self.starts[(row * COLUMNS + first) as usize] as usize;
        let to = self.starts[(row * COLUMNS + last + 1) as usize] as usize;
        for point in &self.points[from..to] {
            visit(point);
        }
    }
}

impl Hit<'_> {
    fn is_nearer(&self, other: &Hit) -> bool {
        self.distance < other.distance || (self.distance == other.distance && self.point.id < other.point.id)
    }
}

/// How near a point must be to become one of the `k` nearest.
fn limit(hits: &[Hit], k: usize) -> f64 {
    if hits.len() < k { f64::INFINITY } else { hits[k - 1].distance }
}

/// Keeps `hits` sorted and no longer than `k`.
fn insert<'a>(hits: &mut Vec<Hit<'a>>, hit: Hit<'a>, k: usize) {
    let mut at = hits.len();
    while at > 0 && hit.is_nearer(&hits[at - 1]) {
        at -= 1;
    }
    hits.insert(at, hit);
    hits.truncate(k);
}

fn main() {
    let points: Vec<Point> = make_pool(POOL_SIZE, 3).iter().map(Point::new).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let max_floor = 800 + rng.below(1200);
        let grid = Grid::new(points.iter().filter(|p| p.floor_cents <= max_floor).collect());
        let mut hash = Hash::default();
        for _ in 0..SEARCHES {
            let centre = Centre::draw(&mut rng, &points);
            let km = 0.5 + rng.float() * 4.5;
            let k = 5 + rng.below(16) as usize;

            let around = grid.within(&centre, km);
            let impressions: u64 = around.iter().map(|hit| u64::from(hit.point.impressions)).sum();
            // Not `sum()`, which gives -0.0 for no hits.
            let total_km = around.iter().fold(0.0, |total, hit| total + to_km(hit.distance));
            hash.add(around.len() as u32);
            hash.add_int(impressions as i64);
            hash.add_float(total_km);
            for hit in grid.nearest(&centre, k) {
                hash.add(hit.point.id);
                hash.add_float(to_km(hit.distance));
            }
        }
        hash.value()
    });
}
