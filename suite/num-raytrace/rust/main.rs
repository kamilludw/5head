use std::ops::{Add, Mul, Sub};

use lib::{Hash, Rng, run};

const WIDTH: u32 = 256;
const HEIGHT: u32 = 192;
const SPHERES: usize = 40;
const LIGHTS: usize = 2;
const REFLECTIONS: u32 = 3;

const NEAR: f64 = 1e-6;
const FAR: f64 = 1000.0;
const AMBIENT: f64 = 0.1;

#[derive(Clone, Copy)]
struct Vector {
    x: f64,
    y: f64,
    z: f64,
}

impl Vector {
    const fn new(x: f64, y: f64, z: f64) -> Self {
        Self { x, y, z }
    }

    fn dot(self, v: Self) -> f64 {
        self.x * v.x + self.y * v.y + self.z * v.z
    }

    fn length(self) -> f64 {
        self.dot(self).sqrt()
    }

    fn unit(self) -> Self {
        self * (1.0 / self.length())
    }
}

impl Add for Vector {
    type Output = Self;

    fn add(self, v: Self) -> Self {
        Self::new(self.x + v.x, self.y + v.y, self.z + v.z)
    }
}

impl Sub for Vector {
    type Output = Self;

    fn sub(self, v: Self) -> Self {
        Self::new(self.x - v.x, self.y - v.y, self.z - v.z)
    }
}

impl Mul<f64> for Vector {
    type Output = Self;

    fn mul(self, k: f64) -> Self {
        Self::new(self.x * k, self.y * k, self.z * k)
    }
}

struct Ray {
    origin: Vector,
    direction: Vector,
}

struct Material {
    colour: Vector,
    reflects: f64,
}

struct Sphere {
    centre: Vector,
    radius: f64,
    material: Material,
}

struct Light {
    position: Vector,
    brightness: f64,
}

struct Scene {
    camera: Vector,
    spheres: Vec<Sphere>,
    lights: Vec<Light>,
}

struct Hit<'a> {
    point: Vector,
    normal: Vector,
    material: &'a Material,
}

const UP: Vector = Vector::new(0.0, 1.0, 0.0);
const WHITE: Vector = Vector::new(1.0, 1.0, 1.0);
const HORIZON: Vector = Vector::new(0.8, 0.85, 0.9);
const ZENITH: Vector = Vector::new(0.25, 0.45, 0.8);
const LIGHT_SQUARE: Material = Material { colour: Vector::new(0.9, 0.9, 0.85), reflects: 0.2 };
const DARK_SQUARE: Material = Material { colour: Vector::new(0.15, 0.2, 0.25), reflects: 0.2 };

impl Ray {
    fn at(&self, distance: f64) -> Vector {
        self.origin + self.direction * distance
    }

    /// Infinity if the ray misses.
    fn distance_to_sphere(&self, sphere: &Sphere) -> f64 {
        let from_centre = self.origin - sphere.centre;
        let b = from_centre.dot(self.direction);
        let c = from_centre.dot(from_centre) - sphere.radius * sphere.radius;
        let discriminant = b * b - c;
        if discriminant < 0.0 {
            return f64::INFINITY;
        }
        let root = discriminant.sqrt();
        if -b - root > NEAR {
            return -b - root;
        }
        if -b + root > NEAR {
            return -b + root;
        }
        f64::INFINITY
    }

    fn distance_to_floor(&self) -> f64 {
        if self.direction.y >= 0.0 {
            return f64::INFINITY;
        }
        let distance = -self.origin.y / self.direction.y;
        if distance > NEAR { distance } else { f64::INFINITY }
    }
}

impl Scene {
    fn find_hit(&self, ray: &Ray) -> Option<Hit<'_>> {
        let mut nearest = FAR;
        let mut found = None;
        for sphere in &self.spheres {
            let distance = ray.distance_to_sphere(sphere);
            if distance < nearest {
                nearest = distance;
                found = Some(sphere);
            }
        }
        let to_floor = ray.distance_to_floor();
        if to_floor < nearest {
            let point = ray.at(to_floor);
            let is_light = (point.x.floor() + point.z.floor()) as i64 & 1 == 0;
            return Some(Hit { point, normal: UP, material: if is_light { &LIGHT_SQUARE } else { &DARK_SQUARE } });
        }
        let sphere = found?;
        let point = ray.at(nearest);
        Some(Hit { point, normal: (point - sphere.centre).unit(), material: &sphere.material })
    }

    /// The light that falls on the point and comes back to the eye without reflections.
    fn shade(&self, hit: &Hit, reflected: Vector) -> Vector {
        let mut diffuse = AMBIENT;
        let mut highlight = 0.0;
        for light in &self.lights {
            let to_light = light.position - hit.point;
            let distance = to_light.length();
            let direction = to_light * (1.0 / distance);
            let facing = hit.normal.dot(direction);
            if facing <= 0.0 {
                continue;
            }
            let shadow_ray = Ray { origin: hit.point, direction };
            if self.spheres.iter().any(|sphere| shadow_ray.distance_to_sphere(sphere) < distance) {
                continue;
            }
            diffuse += light.brightness * facing;
            let mut shine = reflected.dot(direction).max(0.0);
            for _ in 0..5 {
                shine *= shine;
            }
            highlight += light.brightness * shine;
        }
        hit.material.colour * diffuse + WHITE * highlight
    }

    fn trace(&self, ray: &Ray, reflections: u32) -> Vector {
        let Some(hit) = self.find_hit(ray) else { return sky_colour(ray.direction) };
        let reflected = ray.direction - hit.normal * (2.0 * ray.direction.dot(hit.normal));
        let own = self.shade(&hit, reflected);
        if reflections == 0 {
            return own;
        }
        let seen = self.trace(&Ray { origin: hit.point, direction: reflected }, reflections - 1);
        own * (1.0 - hit.material.reflects) + seen * hit.material.reflects
    }

    fn ray_through(&self, column: u32, row: u32) -> Ray {
        let x = (2.0 * (f64::from(column) + 0.5) / f64::from(WIDTH) - 1.0) * 0.8;
        let y = (1.0 - 2.0 * (f64::from(row) + 0.5) / f64::from(HEIGHT)) * 0.6 - 0.15;
        Ray { origin: self.camera, direction: Vector::new(x, y, 1.0).unit() }
    }
}

fn sky_colour(direction: Vector) -> Vector {
    let height = direction.y.max(0.0);
    HORIZON * (1.0 - height) + ZENITH * height
}

fn to_byte(channel: f64) -> u32 {
    (channel.min(1.0).sqrt() * 255.0 + 0.5).floor() as u32
}

fn make_sphere(rng: &mut Rng) -> Sphere {
    // Arguments and struct fields are evaluated in the order written, which is the order the other languages draw in.
    let radius = 0.3 + rng.float() * 0.9;
    Sphere {
        centre: Vector::new(rng.float() * 16.0 - 8.0, radius + rng.float() * 2.0, rng.float() * 16.0 - 4.0),
        radius,
        material: Material {
            colour: Vector::new(0.2 + rng.float() * 0.8, 0.2 + rng.float() * 0.8, 0.2 + rng.float() * 0.8),
            reflects: if rng.below(3) == 0 { 0.7 } else { 0.1 },
        },
    }
}

fn make_light(rng: &mut Rng) -> Light {
    Light {
        position: Vector::new(rng.float() * 20.0 - 10.0, 6.0 + rng.float() * 6.0, rng.float() * 10.0 - 10.0),
        brightness: 0.4 + rng.float() * 0.3,
    }
}

fn make_scene(rng: &mut Rng) -> Scene {
    Scene {
        camera: Vector::new(rng.float() * 4.0 - 2.0, 2.5, -9.0),
        spheres: (0..SPHERES).map(|_| make_sphere(rng)).collect(),
        lights: (0..LIGHTS).map(|_| make_light(rng)).collect(),
    }
}

fn main() {
    run(|i| {
        let scene = make_scene(&mut Rng::new(i));
        let mut hash = Hash::default();
        let mut total = Vector::new(0.0, 0.0, 0.0);
        for row in 0..HEIGHT {
            for column in 0..WIDTH {
                let colour = scene.trace(&scene.ray_through(column, row), REFLECTIONS);
                total = total + colour;
                hash.add(to_byte(colour.x) << 16 | to_byte(colour.y) << 8 | to_byte(colour.z));
            }
        }
        hash.add_float(total.x);
        hash.add_float(total.y);
        hash.add_float(total.z);
        hash.value()
    });
}
