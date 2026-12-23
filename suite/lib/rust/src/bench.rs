use std::time::Instant;

/// Times `iteration` for as many rounds as the first argument says and prints the result as one JSON line.
pub fn run(mut iteration: impl FnMut(u32) -> u32) {
    let rounds: u32 = std::env::args().nth(1).map_or(10, |n| n.parse().expect("iterations must be a number"));
    let mut iterations_ms = Vec::new();
    let mut checksum = Hash::default();
    for i in 0..rounds {
        let start = Instant::now();
        let result = iteration(i);
        iterations_ms.push(start.elapsed().as_secs_f64() * 1e3);
        checksum.add(result);
    }
    print_result(checksum.value(), &iterations_ms);
}

pub fn print_result(checksum: u32, iterations_ms: &[f64]) {
    println!("{{\"checksum\":\"{checksum:08x}\",\"iterationsMs\":{iterations_ms:?}}}");
}

/// xorshift32
pub struct Rng(u32);

impl Rng {
    pub fn new(seed: u32) -> Self {
        // Spread small seeds, and avoid the one state xorshift never leaves.
        Self(seed.wrapping_add(1).wrapping_mul(0x9e37_79b1).max(1))
    }

    pub fn next_u32(&mut self) -> u32 {
        let mut s = self.0;
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        self.0 = s;
        s
    }

    /// An integer in `[0, n)`.
    pub fn below(&mut self, n: u32) -> u32 {
        self.next_u32() % n
    }

    /// A double in `[0, 1)`.
    pub fn float(&mut self) -> f64 {
        f64::from(self.next_u32()) / 4_294_967_296.0
    }
}

/// FNV-1a over 32-bit words.
pub struct Hash(u32);

impl Default for Hash {
    fn default() -> Self {
        Self(0x811c_9dc5)
    }
}

impl Hash {
    pub fn value(&self) -> u32 {
        self.0
    }

    pub fn add(&mut self, n: u32) {
        self.0 = (self.0 ^ n).wrapping_mul(0x0100_0193);
    }

    /// The low 32 bits.
    pub fn add_int(&mut self, n: i64) {
        self.add(n as u32);
    }

    /// The exact bits.
    pub fn add_float(&mut self, x: f64) {
        let bits = x.to_bits();
        self.add((bits >> 32) as u32);
        self.add(bits as u32);
    }

    /// Every code point, then their number.
    pub fn add_string(&mut self, s: &str) {
        let mut length = 0;
        for char in s.chars() {
            self.add(char as u32);
            length += 1;
        }
        self.add(length);
    }

    /// Every byte, then their number.
    pub fn add_bytes(&mut self, bytes: &[u8]) {
        for byte in bytes {
            self.add(u32::from(*byte));
        }
        self.add(bytes.len() as u32);
    }
}
