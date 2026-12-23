use crate::font::glyph;

#[derive(Clone, Copy)]
pub struct Colour {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

#[derive(Clone, Copy)]
pub struct RoundedRect {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
    pub radius: i32,
}

impl RoundedRect {
    pub fn circle(centre_x: i32, centre_y: i32, radius: i32) -> Self {
        Self { x: centre_x - radius, y: centre_y - radius, width: 2 * radius, height: 2 * radius, radius }
    }

    /// How many pixels the rounded corners take from either end of a row.
    fn corner_inset(&self, row: i32) -> i32 {
        // Twice the distance between the centres of the row and of the corner's circle.
        let distance = (2 * (self.radius - row) - 1).max(2 * (row - self.height + self.radius) + 1);
        if distance < 0 {
            return 0;
        }
        let chord = f64::from(4 * self.radius * self.radius - distance * distance).sqrt();
        (f64::from(self.radius) - chord / 2.0 - 0.5).ceil() as i32
    }
}

pub struct Canvas {
    width: usize,
    height: usize,
    /// RGBA, row by row.
    pixels: Vec<u8>,
}

impl Canvas {
    pub fn new(width: usize, height: usize) -> Self {
        Self { width, height, pixels: vec![0; width * height * 4] }
    }

    pub fn width(&self) -> usize {
        self.width
    }

    pub fn fill_gradient(&mut self, from: Colour, to: Colour, dx: usize, dy: usize) {
        let length = self.width * dx + self.height * dy;
        let step_x = (dx << 24) / length;
        let step_y = (dy << 24) / length;
        let channel =
            |from: u8, to: u8, t: i32| (i32::from(from) + (((i32::from(to) - i32::from(from)) * t) >> 16)) as u8;
        for (y, row) in self.pixels.chunks_exact_mut(self.width * 4).enumerate() {
            for (x, pixel) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let t = ((x * step_x + y * step_y) >> 8) as i32;
                pixel[0] = channel(from.r, to.r, t);
                pixel[1] = channel(from.g, to.g, t);
                pixel[2] = channel(from.b, to.b, t);
                pixel[3] = 255;
            }
        }
    }

    pub fn fill_rect(&mut self, rect: RoundedRect, colour: Colour) {
        for row in 0..rect.height {
            let inset = rect.corner_inset(row);
            self.fill_span(rect.y + row, rect.x + inset, rect.x + rect.width - inset, colour);
        }
    }

    pub fn draw_text(&mut self, x: i32, y: i32, scale: i32, text: &str, colour: Colour) {
        let mut left = x;
        for char in text.chars() {
            for (row, bits) in (0..).zip(glyph(char)) {
                for column in 0..5 {
                    if (bits >> (4 - column)) & 1 == 0 {
                        continue;
                    }
                    let from = left + column * scale;
                    for line in 0..scale {
                        self.fill_span(y + row * scale + line, from, from + scale, colour);
                    }
                }
            }
            left += 6 * scale;
        }
    }

    pub fn drop_shadow(&mut self, rect: RoundedRect, blur: i32, colour: Colour) {
        let margin = 2 * blur;
        let mask = blurred_mask(rect, blur, margin);
        let mask_width = rect.width + 2 * margin;
        let mask_height = rect.height + 2 * margin;
        let (left, top) = (rect.x - margin, rect.y - margin);
        for py in top.max(0)..(top + mask_height).min(self.height as i32) {
            for px in left.max(0)..(left + mask_width).min(self.width as i32) {
                let coverage = mask[((py - top) * mask_width + px - left) as usize];
                let offset = (py as usize * self.width + px as usize) * 4;
                blend(
                    &mut self.pixels[offset..offset + 4],
                    colour,
                    over_255(u32::from(coverage) * u32::from(colour.a)),
                );
            }
        }
    }

    /// The new size must be smaller than this one in both directions.
    pub fn shrink(&self, width: usize, height: usize) -> Self {
        let mut out = Self::new(width, height);
        let stride = self.width * 4;
        let step_x = (self.width << 16) / width;
        let step_y = (self.height << 16) / height;
        for (y, out_row) in out.pixels.chunks_exact_mut(width * 4).enumerate() {
            let source_y = y * step_y + ((step_y - 65_536) >> 1);
            let weight_y = (source_y >> 8) as u32 & 255;
            let row = (source_y >> 16) * stride;
            for (x, pixel) in out_row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let source_x = x * step_x + ((step_x - 65_536) >> 1);
                let weight_x = (source_x >> 8) as u32 & 255;
                let at = row + (source_x >> 16) * 4;
                for (channel, value) in (at..).zip(pixel) {
                    let source = |offset: usize| u32::from(self.pixels[channel + offset]);
                    let above = source(0) * (256 - weight_x) + source(4) * weight_x;
                    let below = source(stride) * (256 - weight_x) + source(stride + 4) * weight_x;
                    *value = ((above * (256 - weight_y) + below * weight_y + 32_768) >> 16) as u8;
                }
            }
        }
        out
    }

    /// The image as PNG stores it before compression: each row after a byte that says it is not filtered.
    pub fn scanlines(&self) -> Vec<u8> {
        let mut lines = Vec::with_capacity((self.width * 4 + 1) * self.height);
        for row in self.pixels.chunks_exact(self.width * 4) {
            lines.push(0);
            lines.extend_from_slice(row);
        }
        lines
    }

    fn fill_span(&mut self, y: i32, from: i32, to: i32, colour: Colour) {
        if y < 0 || y >= self.height as i32 {
            return;
        }
        let row = y as usize * self.width;
        for x in from.max(0)..to.min(self.width as i32) {
            let offset = (row + x as usize) * 4;
            blend(&mut self.pixels[offset..offset + 4], colour, colour.a.into());
        }
    }
}

fn blend(pixel: &mut [u8], colour: Colour, alpha: u32) {
    let mix = |over: u8, under: u8| over_255(u32::from(over) * alpha + u32::from(under) * (255 - alpha)) as u8;
    pixel[0] = mix(colour.r, pixel[0]);
    pixel[1] = mix(colour.g, pixel[1]);
    pixel[2] = mix(colour.b, pixel[2]);
}

/// `x / 255` rounded to the nearest integer, for the products of two bytes.
fn over_255(x: u32) -> u32 {
    (x + 128 + ((x + 128) >> 8)) >> 8
}

fn blurred_mask(rect: RoundedRect, blur: i32, margin: i32) -> Vec<u8> {
    let mask_width = rect.width + 2 * margin;
    let mask_height = rect.height + 2 * margin;
    let mut mask = vec![0; (mask_width * mask_height) as usize];
    for row in 0..rect.height {
        let inset = rect.corner_inset(row);
        let start = (row + margin) * mask_width + margin;
        mask[(start + inset) as usize..(start + rect.width - inset) as usize].fill(255);
    }
    let mut rows_done = vec![0; mask.len()];
    for _ in 0..2 {
        blur_rows(&mask, &mut rows_done, mask_width as usize, blur as usize);
        blur_columns(&rows_done, &mut mask, mask_width as usize, blur as usize);
    }
    mask
}

fn blur_rows(source: &[u8], target: &mut [u8], width: usize, radius: usize) {
    let reciprocal = 65_536 / (2 * radius as u32 + 1);
    for (source, target) in source.chunks_exact(width).zip(target.chunks_exact_mut(width)) {
        let mut sum: u32 = source[..radius].iter().map(|value| u32::from(*value)).sum();
        for x in 0..width {
            if x + radius < width {
                sum += u32::from(source[x + radius]);
            }
            if x > radius {
                sum -= u32::from(source[x - radius - 1]);
            }
            target[x] = ((sum * reciprocal + 32_768) >> 16) as u8;
        }
    }
}

/// Keeps one running sum per column, so that memory is read row by row.
fn blur_columns(source: &[u8], target: &mut [u8], width: usize, radius: usize) {
    let reciprocal = 65_536 / (2 * radius as u32 + 1);
    let reach = radius * width;
    let mut sums = vec![0u32; width];
    for (i, value) in source[..reach].iter().enumerate() {
        sums[i % width] += u32::from(*value);
    }
    for row in (0..source.len()).step_by(width) {
        for (x, sum) in sums.iter_mut().enumerate() {
            if row + reach < source.len() {
                *sum += u32::from(source[row + reach + x]);
            }
            if row > reach {
                *sum -= u32::from(source[row - reach - width + x]);
            }
            target[row + x] = ((*sum * reciprocal + 32_768) >> 16) as u8;
        }
    }
}

/// `line_length` must stay below 3800, or the sums outgrow 31 bits before they are reduced.
pub fn adler32(bytes: &[u8], line_length: usize) -> u32 {
    let (mut a, mut b) = (1, 0);
    for line in bytes.chunks_exact(line_length) {
        for value in line {
            a += u32::from(*value);
            b += a;
        }
        a %= 65_521;
        b %= 65_521;
    }
    b << 16 | a
}

const CRC_TABLE: [u32; 256] = {
    let mut table = [0; 256];
    let mut n = 0;
    while n < 256 {
        let mut c = n as u32;
        let mut bit = 0;
        while bit < 8 {
            c = if c & 1 == 1 { 0xedb8_8320 ^ (c >> 1) } else { c >> 1 };
            bit += 1;
        }
        table[n] = c;
        n += 1;
    }
    table
};

pub fn crc32(bytes: &[u8]) -> u32 {
    !bytes.iter().fold(!0, |crc, value| CRC_TABLE[usize::from(crc as u8 ^ value)] ^ (crc >> 8))
}
