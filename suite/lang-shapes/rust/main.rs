use std::f64::consts::PI;

use lib::math::{cos, sin};
use lib::{Hash, Rng, run};

const SHAPES: u32 = 300_000;
const DRIFTS: usize = 64;
const SAMPLES: usize = 200_000;
const WORLD: f64 = 4000.0;
const WINDOW: f64 = 2000.0;

#[derive(Clone, Copy)]
enum Kind {
    Rectangle,
    Circle,
    Ellipse,
    Triangle,
    Ring,
    Capsule,
    RoundedRectangle,
    Polygon,
}
const KINDS: usize = 8;

struct Point {
    x: f64,
    y: f64,
}

struct Bounds {
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
}

trait Shape {
    fn kind(&self) -> Kind;
    fn area(&self) -> f64;
    fn bounds(&self) -> Bounds;
    fn contains(&self, x: f64, y: f64) -> bool;
    fn move_by(&mut self, dx: f64, dy: f64);
}

impl Point {
    fn move_by(&mut self, dx: f64, dy: f64) {
        self.x += dx;
        self.y += dy;
    }
}

impl Bounds {
    fn around(centre: &Point, radius_x: f64, radius_y: f64) -> Self {
        Self {
            min_x: centre.x - radius_x,
            min_y: centre.y - radius_y,
            max_x: centre.x + radius_x,
            max_y: centre.y + radius_y,
        }
    }

    fn overlaps(&self, other: &Self) -> bool {
        self.min_x <= other.max_x && self.max_x >= other.min_x && self.min_y <= other.max_y && self.max_y >= other.min_y
    }
}

struct Rectangle {
    at: Point,
    width: f64,
    height: f64,
}

impl Shape for Rectangle {
    fn kind(&self) -> Kind {
        Kind::Rectangle
    }

    fn area(&self) -> f64 {
        self.width * self.height
    }

    fn bounds(&self) -> Bounds {
        let Point { x, y } = self.at;
        Bounds { min_x: x, min_y: y, max_x: x + self.width, max_y: y + self.height }
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        x >= self.at.x && x <= self.at.x + self.width && y >= self.at.y && y <= self.at.y + self.height
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        self.at.move_by(dx, dy);
    }
}

struct Circle {
    centre: Point,
    radius: f64,
}

impl Shape for Circle {
    fn kind(&self) -> Kind {
        Kind::Circle
    }

    fn area(&self) -> f64 {
        PI * self.radius * self.radius
    }

    fn bounds(&self) -> Bounds {
        Bounds::around(&self.centre, self.radius, self.radius)
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        let dx = x - self.centre.x;
        let dy = y - self.centre.y;
        dx * dx + dy * dy <= self.radius * self.radius
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        self.centre.move_by(dx, dy);
    }
}

struct Ellipse {
    centre: Point,
    radius_x: f64,
    radius_y: f64,
}

impl Shape for Ellipse {
    fn kind(&self) -> Kind {
        Kind::Ellipse
    }

    fn area(&self) -> f64 {
        PI * self.radius_x * self.radius_y
    }

    fn bounds(&self) -> Bounds {
        Bounds::around(&self.centre, self.radius_x, self.radius_y)
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        let dx = (x - self.centre.x) / self.radius_x;
        let dy = (y - self.centre.y) / self.radius_y;
        dx * dx + dy * dy <= 1.0
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        self.centre.move_by(dx, dy);
    }
}

struct Triangle {
    a: Point,
    b: Point,
    c: Point,
}

/// Twice the signed area of the triangle a, b, (x, y).
fn cross(a: &Point, b: &Point, x: f64, y: f64) -> f64 {
    (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)
}

impl Shape for Triangle {
    fn kind(&self) -> Kind {
        Kind::Triangle
    }

    fn area(&self) -> f64 {
        cross(&self.a, &self.b, self.c.x, self.c.y).abs() / 2.0
    }

    fn bounds(&self) -> Bounds {
        let Self { a, b, c } = self;
        Bounds {
            min_x: a.x.min(b.x).min(c.x),
            min_y: a.y.min(b.y).min(c.y),
            max_x: a.x.max(b.x).max(c.x),
            max_y: a.y.max(b.y).max(c.y),
        }
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        let ab = cross(&self.a, &self.b, x, y);
        let bc = cross(&self.b, &self.c, x, y);
        let ca = cross(&self.c, &self.a, x, y);
        (ab >= 0.0 && bc >= 0.0 && ca >= 0.0) || (ab <= 0.0 && bc <= 0.0 && ca <= 0.0)
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        for corner in [&mut self.a, &mut self.b, &mut self.c] {
            corner.move_by(dx, dy);
        }
    }
}

struct Ring {
    centre: Point,
    outer: f64,
    inner: f64,
}

impl Shape for Ring {
    fn kind(&self) -> Kind {
        Kind::Ring
    }

    fn area(&self) -> f64 {
        PI * (self.outer * self.outer - self.inner * self.inner)
    }

    fn bounds(&self) -> Bounds {
        Bounds::around(&self.centre, self.outer, self.outer)
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        let dx = x - self.centre.x;
        let dy = y - self.centre.y;
        let square = dx * dx + dy * dy;
        square <= self.outer * self.outer && square >= self.inner * self.inner
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        self.centre.move_by(dx, dy);
    }
}

struct Capsule {
    from: Point,
    /// From one end of the segment to the other; never negative.
    along: Point,
    radius: f64,
}

impl Shape for Capsule {
    fn kind(&self) -> Kind {
        Kind::Capsule
    }

    fn area(&self) -> f64 {
        let length = (self.along.x * self.along.x + self.along.y * self.along.y).sqrt();
        PI * self.radius * self.radius + 2.0 * self.radius * length
    }

    fn bounds(&self) -> Bounds {
        let Self { from, along, radius } = self;
        Bounds {
            min_x: from.x - radius,
            min_y: from.y - radius,
            max_x: from.x + along.x + radius,
            max_y: from.y + along.y + radius,
        }
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        let Self { from, along, radius } = self;
        let dx = x - from.x;
        let dy = y - from.y;
        let t = (dx * along.x + dy * along.y) / (along.x * along.x + along.y * along.y);
        let nearest = t.clamp(0.0, 1.0);
        let away_x = dx - nearest * along.x;
        let away_y = dy - nearest * along.y;
        away_x * away_x + away_y * away_y <= radius * radius
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        self.from.move_by(dx, dy);
    }
}

struct RoundedRectangle {
    at: Point,
    width: f64,
    height: f64,
    corner: f64,
}

impl Shape for RoundedRectangle {
    fn kind(&self) -> Kind {
        Kind::RoundedRectangle
    }

    fn area(&self) -> f64 {
        self.width * self.height - (4.0 - PI) * self.corner * self.corner
    }

    fn bounds(&self) -> Bounds {
        let Point { x, y } = self.at;
        Bounds { min_x: x, min_y: y, max_x: x + self.width, max_y: y + self.height }
    }

    /// Within `corner` of the rectangle that the centres of the four corner circles span.
    fn contains(&self, x: f64, y: f64) -> bool {
        let Self { at, width, height, corner } = self;
        let dx = (at.x + corner - x).max(0.0).max(x - (at.x + width - corner));
        let dy = (at.y + corner - y).max(0.0).max(y - (at.y + height - corner));
        dx * dx + dy * dy <= corner * corner
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        self.at.move_by(dx, dy);
    }
}

struct Polygon {
    corners: Vec<Point>,
}

impl Polygon {
    /// Every side as the corner it comes from and the one it goes to.
    fn sides(&self) -> impl Iterator<Item = (&Point, &Point)> {
        self.corners.last().into_iter().chain(&self.corners).zip(&self.corners)
    }
}

impl Shape for Polygon {
    fn kind(&self) -> Kind {
        Kind::Polygon
    }

    fn area(&self) -> f64 {
        self.sides().fold(0.0, |sum, (last, corner)| sum + (last.x * corner.y - corner.x * last.y)).abs() / 2.0
    }

    fn bounds(&self) -> Bounds {
        let mut bounds =
            Bounds { min_x: f64::INFINITY, min_y: f64::INFINITY, max_x: f64::NEG_INFINITY, max_y: f64::NEG_INFINITY };
        for corner in &self.corners {
            bounds.min_x = bounds.min_x.min(corner.x);
            bounds.min_y = bounds.min_y.min(corner.y);
            bounds.max_x = bounds.max_x.max(corner.x);
            bounds.max_y = bounds.max_y.max(corner.y);
        }
        bounds
    }

    fn contains(&self, x: f64, y: f64) -> bool {
        let mut inside = false;
        for (last, corner) in self.sides() {
            if (corner.y > y) != (last.y > y)
                && x < (last.x - corner.x) * (y - corner.y) / (last.y - corner.y) + corner.x
            {
                inside = !inside;
            }
        }
        inside
    }

    fn move_by(&mut self, dx: f64, dy: f64) {
        for corner in &mut self.corners {
            corner.move_by(dx, dy);
        }
    }
}

fn draw_size(rng: &mut Rng) -> f64 {
    4.0 + rng.float() * 36.0
}

fn draw_shape(rng: &mut Rng) -> Box<dyn Shape> {
    let kind = rng.below(KINDS as u32);
    let x = rng.float() * WORLD;
    let y = rng.float() * WORLD;
    let at = Point { x, y };
    // Struct fields are evaluated in the order written, which is the order the other languages draw in.
    match kind {
        0 => Box::new(Rectangle { at, width: draw_size(rng), height: draw_size(rng) }),
        1 => Box::new(Circle { centre: at, radius: draw_size(rng) }),
        2 => Box::new(Ellipse { centre: at, radius_x: draw_size(rng), radius_y: draw_size(rng) }),
        3 => {
            let b = Point { x: x + draw_size(rng), y: y + draw_size(rng) };
            let c = Point { x: x - draw_size(rng), y: y + draw_size(rng) };
            Box::new(Triangle { a: at, b, c })
        }
        4 => {
            let outer = draw_size(rng);
            Box::new(Ring { centre: at, outer, inner: outer * rng.float() })
        }
        5 => {
            let along = Point { x: draw_size(rng), y: draw_size(rng) };
            Box::new(Capsule { from: at, along, radius: draw_size(rng) / 2.0 })
        }
        6 => {
            let width = draw_size(rng);
            let height = draw_size(rng);
            Box::new(RoundedRectangle { at, width, height, corner: rng.float() * width.min(height) / 2.0 })
        }
        _ => {
            let count = 5 + rng.below(4);
            let corners = (0..count)
                .map(|k| {
                    let angle = f64::from(k) / f64::from(count) * 2.0 * PI;
                    let distance = draw_size(rng);
                    Point { x: x + distance * cos(angle), y: y + distance * sin(angle) }
                })
                .collect();
            Box::new(Polygon { corners })
        }
    }
}

#[derive(Default)]
struct Total {
    count: u32,
    area: f64,
    hits: u32,
}

fn main() {
    let mut setup = Rng::new(11);
    let mut shapes: Vec<Box<dyn Shape>> = (0..SHAPES).map(|_| draw_shape(&mut setup)).collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let drifts: [(f64, f64); DRIFTS] =
            std::array::from_fn(|_| ((rng.float() - 0.5) * 8.0, (rng.float() - 0.5) * 8.0));
        let min_x = rng.float() * WINDOW;
        let min_y = rng.float() * WINDOW;
        let window = Bounds { min_x, min_y, max_x: min_x + WINDOW, max_y: min_y + WINDOW };
        let mut totals: [Total; KINDS] = Default::default();

        for (j, shape) in shapes.iter_mut().enumerate() {
            let (dx, dy) = drifts[j % DRIFTS];
            shape.move_by(dx, dy);
            if !shape.bounds().overlaps(&window) {
                continue;
            }
            let total = &mut totals[shape.kind() as usize];
            total.count += 1;
            total.area += shape.area();
        }

        for _ in 0..SAMPLES {
            let shape = &shapes[rng.below(SHAPES) as usize];
            let bounds = shape.bounds();
            let x = bounds.min_x + rng.float() * (bounds.max_x - bounds.min_x);
            let y = bounds.min_y + rng.float() * (bounds.max_y - bounds.min_y);
            if shape.contains(x, y) {
                totals[shape.kind() as usize].hits += 1;
            }
        }

        let mut hash = Hash::default();
        for total in &totals {
            hash.add(total.count);
            hash.add_float(total.area);
            hash.add(total.hits);
        }
        hash.value()
    });
}
