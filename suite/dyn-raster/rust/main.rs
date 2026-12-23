use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

mod font;
mod raster;

use raster::{Canvas, Colour, RoundedRect, adler32, crc32};

const WIDTH: u32 = 1280;
const HEIGHT: u32 = 720;
const WHITE: Colour = Colour { r: 255, g: 255, b: 255, a: 255 };
const INK: Colour = Colour { r: 24, g: 26, b: 38, a: 255 };
const SHADOW: Colour = Colour { r: 0, g: 0, b: 0, a: 150 };
const PRODUCTS: [&str; 8] =
    ["UMBRELLA", "RAIN COAT", "BOOTS & CO", "SUN CREAM", "THERMOS", "EARBUDS", "SCARF", "LEMONADE"];

/// Like `Rng::below`, for signed coordinates.
fn below(rng: &mut Rng, n: u32) -> i32 {
    rng.below(n) as i32
}

fn make_colour(rng: &mut Rng, a: u8) -> Colour {
    Colour { r: rng.below(256) as u8, g: rng.below(256) as u8, b: rng.below(256) as u8, a }
}

fn make_scene(rng: &mut Rng, screen: &Screen) -> Canvas {
    let mut canvas = Canvas::new(WIDTH as usize, HEIGHT as usize);
    let (from, to) = (make_colour(rng, 255), make_colour(rng, 255));
    canvas.fill_gradient(from, to, rng.below(4) as usize, 1 + rng.below(3) as usize);
    for _ in 0..16 {
        let circle = RoundedRect::circle(below(rng, WIDTH), below(rng, HEIGHT), 20 + below(rng, 180));
        let alpha = 20 + rng.below(60) as u8;
        canvas.fill_rect(circle, make_colour(rng, alpha));
    }
    let city = screen.city.to_uppercase();
    canvas.draw_text(66, 46, 8, &city, SHADOW);
    canvas.draw_text(60, 40, 8, &city, WHITE);
    for n in 0..3 {
        let y = 150 + below(rng, 30);
        draw_card(&mut canvas, rng, 60 + n * 400, y);
    }
    canvas.fill_rect(RoundedRect { x: 40, y: 640, width: WIDTH as i32 - 80, height: 50, radius: 12 }, SHADOW);
    let Screen { code, open_hour, close_hour, .. } = screen;
    let footer = format!("{} - {code} - OPEN {open_hour}-{close_hour}!", screen.name.to_uppercase());
    canvas.draw_text(60, 655, 3, &footer, WHITE);
    canvas
}

fn draw_card(canvas: &mut Canvas, rng: &mut Rng, x: i32, y: i32) {
    let card = RoundedRect { x, y, width: 360, height: 420, radius: 8 + below(rng, 40) };
    let accent = make_colour(rng, 255);
    canvas.drop_shadow(RoundedRect { x: x + 8, y: y + 12, ..card }, 6 + below(rng, 12), SHADOW);
    canvas.fill_rect(card, Colour { a: 225, ..WHITE });
    canvas.fill_rect(RoundedRect { x: x + 30, y: y + 90, width: 300, height: 160, radius: 16 }, accent);
    canvas.draw_text(x + 30, y + 40, 5, PRODUCTS[rng.below(8) as usize], INK);
    canvas.draw_text(x + 30, y + 280, 8, &format!("€{}.{}", 1 + rng.below(99), 10 + rng.below(90)), INK);
    canvas.draw_text(x + 30, y + 365, 3, &format!("ONLY {} LEFT", 1 + rng.below(20)), accent);
    canvas.fill_rect(RoundedRect::circle(x + 325, y + 220, 55), Colour { r: 214, g: 30, b: 48, a: 240 });
    canvas.draw_text(x + 279, y + 206, 4, &format!("-{}%", 10 + rng.below(80)), WHITE);
}

fn main() {
    let pool = make_pool(1000, 1);

    run(|i| {
        let mut rng = Rng::new(i);
        let screen = &pool[rng.below(pool.len() as u32) as usize];
        let image = make_scene(&mut rng, screen).shrink(800, 450);
        let lines = image.scanlines();
        let mut hash = Hash::default();
        hash.add(adler32(&lines, 1 + image.width() * 4));
        hash.add(crc32(&lines));
        hash.value()
    });
}
