use lib::pool::{Screen as PoolScreen, make_pool};
use lib::{Hash, Rng, run};

const REQUESTS: u32 = 2048;
const PER_ITERATION: u32 = 16_000;
const NOW_US: u64 = 1_798_000_000_000_000;
const PLACES: [&str; 6] = ["", "Main hall", "Café am Bahnhof", "Østre gate", "駅前 2番", "Rooftop 🌇 west"];

#[derive(Default)]
struct Request {
    id: String,
    received_us: u64,
    test: bool,
    screen: Screen,
    spots: Vec<Spot>,
    blocked_categories: Vec<u64>,
    blocked_domains: Vec<String>,
}

#[derive(Default)]
struct Screen {
    code: String,
    place: String,
    lat_micro: i64,
    lon_micro: i64,
    width: u64,
    height: u64,
    token: Vec<u8>,
}

#[derive(Default)]
struct Spot {
    id: u64,
    floor: f64,
    impressions: f64,
    durations_ms: Vec<u64>,
    deals: Vec<Deal>,
}

#[derive(Default)]
struct Deal {
    id: String,
    price: f64,
    balance_micros: i64,
}

/// What the reader does not know yet.
struct Trace {
    session: u64,
    shard: u32,
    origin: String,
}

const VARINT: u64 = 0;
const FIXED64: u64 = 1;
const BYTES: u64 = 2;
const FIXED32: u64 = 5;

const MAX_VARINT_SIZE: usize = 8;
const MAX_INT: u64 = (1 << 53) - 1;

// --- Writing

struct Writer {
    bytes: Vec<u8>,
}

impl Writer {
    fn int(&mut self, field: u64, n: u64) {
        if n == 0 {
            return;
        }
        self.varint(field << 3 | VARINT);
        self.varint(n);
    }

    fn signed(&mut self, field: u64, n: i64) {
        self.int(field, if n < 0 { -2 * n - 1 } else { 2 * n } as u64);
    }

    fn bool(&mut self, field: u64, value: bool) {
        self.int(field, value.into());
    }

    fn double(&mut self, field: u64, x: f64) {
        if x == 0.0 {
            return;
        }
        self.varint(field << 3 | FIXED64);
        let bits = x.to_bits();
        self.bytes.extend((0..8).map(|n| (bits >> (8 * n)) as u8));
    }

    fn fixed32(&mut self, field: u64, x: u32) {
        if x == 0 {
            return;
        }
        self.varint(field << 3 | FIXED32);
        self.bytes.extend((0..4).map(|n| (x >> (8 * n)) as u8));
    }

    fn text(&mut self, field: u64, text: &str) {
        if !text.is_empty() {
            self.text_element(field, text);
        }
    }

    /// Written even if empty.
    fn text_element(&mut self, field: u64, text: &str) {
        let start = self.open(field);
        self.bytes.extend_from_slice(text.as_bytes());
        self.close(start);
    }

    fn blob(&mut self, field: u64, bytes: &[u8]) {
        if bytes.is_empty() {
            return;
        }
        let start = self.open(field);
        self.bytes.extend_from_slice(bytes);
        self.close(start);
    }

    fn packed(&mut self, field: u64, numbers: &[u64]) {
        if numbers.is_empty() {
            return;
        }
        let start = self.open(field);
        for &n in numbers {
            self.varint(n);
        }
        self.close(start);
    }

    /// Starts something nested; returns where its content starts, for `close`.
    fn open(&mut self, field: u64) -> usize {
        self.varint(field << 3 | BYTES);
        self.bytes.push(0);
        self.bytes.len()
    }

    fn close(&mut self, start: usize) {
        let end = self.bytes.len();
        let mut length = end - start;
        let mut extra = 0;
        while length >> (7 * extra) > 127 {
            self.bytes.push(0);
            extra += 1;
        }
        if extra > 0 {
            self.bytes.copy_within(start..end, start + extra);
        }
        let mut at = start - 1;
        while length > 127 {
            self.bytes[at] = length as u8 | 128;
            length >>= 7;
            at += 1;
        }
        self.bytes[at] = length as u8;
    }

    fn varint(&mut self, mut n: u64) {
        while n > 127 {
            self.bytes.push(n as u8 | 128);
            n >>= 7;
        }
        self.bytes.push(n as u8);
    }
}

impl Screen {
    fn write(&self, w: &mut Writer) {
        w.text(1, &self.code);
        w.text(2, &self.place);
        w.signed(3, self.lat_micro);
        w.signed(4, self.lon_micro);
        w.int(5, self.width);
        w.int(6, self.height);
        w.blob(7, &self.token);
    }
}

impl Deal {
    fn write(&self, w: &mut Writer) {
        w.text(1, &self.id);
        w.double(2, self.price);
        w.signed(3, self.balance_micros);
    }
}

impl Spot {
    fn write(&self, w: &mut Writer) {
        w.int(1, self.id);
        w.double(2, self.floor);
        w.double(3, self.impressions);
        w.packed(4, &self.durations_ms);
        for deal in &self.deals {
            let start = w.open(5);
            deal.write(w);
            w.close(start);
        }
    }
}

fn encode(request: &Request, trace: &Trace) -> Vec<u8> {
    let mut w = Writer { bytes: Vec::with_capacity(512) };
    w.text(1, &request.id);
    w.int(2, request.received_us);
    w.bool(3, request.test);
    let start = w.open(4);
    request.screen.write(&mut w);
    w.close(start);
    for spot in &request.spots {
        let start = w.open(5);
        spot.write(&mut w);
        w.close(start);
    }
    w.packed(6, &request.blocked_categories);
    for domain in &request.blocked_domains {
        w.text_element(7, domain);
    }
    w.int(16, trace.session);
    w.fixed32(17, trace.shard);
    w.text(18, &trace.origin);
    w.bytes
}

// --- Reading

#[derive(Clone, Copy)]
enum Fault {
    Truncated = 1,
    Varint,
    Tag,
    Text,
    Double,
}

struct Reader<'a> {
    bytes: &'a [u8],
}

impl<'a> Reader<'a> {
    /// The field and wire type of the next value, or `None` at the end.
    fn next_tag(&mut self) -> Result<Option<(u64, u64)>, Fault> {
        if self.bytes.is_empty() {
            return Ok(None);
        }
        let tag = self.varint()?;
        if tag < 8 {
            return Err(Fault::Tag);
        }
        Ok(Some((tag >> 3, tag & 7)))
    }

    fn varint(&mut self) -> Result<u64, Fault> {
        let mut value = 0;
        for n in 0..MAX_VARINT_SIZE {
            let byte = self.take(1)?[0];
            value |= u64::from(byte & 127) << (7 * n);
            if byte < 128 {
                if value > MAX_INT {
                    break;
                }
                return Ok(value);
            }
        }
        Err(Fault::Varint)
    }

    fn signed(&mut self) -> Result<i64, Fault> {
        let n = self.varint()? as i64;
        Ok(n >> 1 ^ -(n & 1))
    }

    fn bool(&mut self) -> Result<bool, Fault> {
        Ok(self.varint()? != 0)
    }

    fn double(&mut self) -> Result<f64, Fault> {
        let bytes = self.take(8)?;
        let bits = bytes.iter().rev().fold(0, |bits, &byte| bits << 8 | u64::from(byte));
        let x = f64::from_bits(bits);
        if x.is_finite() { Ok(x) } else { Err(Fault::Double) }
    }

    fn nested(&mut self) -> Result<Reader<'a>, Fault> {
        let length = self.varint()?;
        Ok(Reader { bytes: self.take(length as usize)? })
    }

    fn blob(&mut self) -> Result<Vec<u8>, Fault> {
        Ok(self.nested()?.bytes.to_vec())
    }

    fn text(&mut self) -> Result<String, Fault> {
        let text = str::from_utf8(self.nested()?.bytes).map_err(|_| Fault::Text)?;
        Ok(text.to_owned())
    }

    /// Appends a packed list.
    fn packed(&mut self, numbers: &mut Vec<u64>) -> Result<(), Fault> {
        let mut list = self.nested()?;
        while !list.bytes.is_empty() {
            numbers.push(list.varint()?);
        }
        Ok(())
    }

    fn skip(&mut self, wire: u64) -> Result<(), Fault> {
        match wire {
            VARINT => self.varint().map(drop),
            FIXED64 => self.take(8).map(drop),
            BYTES => self.nested().map(drop),
            FIXED32 => self.take(4).map(drop),
            _ => Err(Fault::Tag),
        }
    }

    fn take(&mut self, size: usize) -> Result<&'a [u8], Fault> {
        let (taken, rest) = self.bytes.split_at_checked(size).ok_or(Fault::Truncated)?;
        self.bytes = rest;
        Ok(taken)
    }
}

impl Screen {
    fn read(mut r: Reader) -> Result<Self, Fault> {
        let mut screen = Self::default();
        while let Some(tag) = r.next_tag()? {
            match tag {
                (1, BYTES) => screen.code = r.text()?,
                (2, BYTES) => screen.place = r.text()?,
                (3, VARINT) => screen.lat_micro = r.signed()?,
                (4, VARINT) => screen.lon_micro = r.signed()?,
                (5, VARINT) => screen.width = r.varint()?,
                (6, VARINT) => screen.height = r.varint()?,
                (7, BYTES) => screen.token = r.blob()?,
                (_, wire) => r.skip(wire)?,
            }
        }
        Ok(screen)
    }
}

impl Deal {
    fn read(mut r: Reader) -> Result<Self, Fault> {
        let mut deal = Self::default();
        while let Some(tag) = r.next_tag()? {
            match tag {
                (1, BYTES) => deal.id = r.text()?,
                (2, FIXED64) => deal.price = r.double()?,
                (3, VARINT) => deal.balance_micros = r.signed()?,
                (_, wire) => r.skip(wire)?,
            }
        }
        Ok(deal)
    }
}

impl Spot {
    fn read(mut r: Reader) -> Result<Self, Fault> {
        let mut spot = Self::default();
        while let Some(tag) = r.next_tag()? {
            match tag {
                (1, VARINT) => spot.id = r.varint()?,
                (2, FIXED64) => spot.floor = r.double()?,
                (3, FIXED64) => spot.impressions = r.double()?,
                (4, BYTES) => r.packed(&mut spot.durations_ms)?,
                (5, BYTES) => spot.deals.push(Deal::read(r.nested()?)?),
                (_, wire) => r.skip(wire)?,
            }
        }
        Ok(spot)
    }
}

fn decode(bytes: &[u8]) -> Result<Request, Fault> {
    let mut r = Reader { bytes };
    let mut request = Request::default();
    while let Some(tag) = r.next_tag()? {
        match tag {
            (1, BYTES) => request.id = r.text()?,
            (2, VARINT) => request.received_us = r.varint()?,
            (3, VARINT) => request.test = r.bool()?,
            (4, BYTES) => request.screen = Screen::read(r.nested()?)?,
            (5, BYTES) => request.spots.push(Spot::read(r.nested()?)?),
            (6, BYTES) => r.packed(&mut request.blocked_categories)?,
            (7, BYTES) => request.blocked_domains.push(r.text()?),
            (_, wire) => r.skip(wire)?,
        }
    }
    Ok(request)
}

// --- The requests

fn repeat<T>(count: u32, make: impl FnMut(u32) -> T) -> Vec<T> {
    (0..count).map(make).collect()
}

fn make_deal(rng: &mut Rng) -> Deal {
    Deal {
        id: format!("deal-{}", rng.below(100_000)),
        price: f64::from(rng.below(5000)) / 100.0,
        balance_micros: ((rng.float() - 0.5) * (1u64 << 50) as f64).floor() as i64,
    }
}

fn make_spot(rng: &mut Rng, id: u64) -> Spot {
    Spot {
        id,
        floor: f64::from(rng.below(2000)) / 100.0,
        impressions: 1.0 + rng.float() * 40.0,
        durations_ms: repeat(1 + rng.below(4), |_| u64::from(1000 * (5 + rng.below(26)))),
        deals: repeat(rng.below(4), |_| make_deal(rng)),
    }
}

fn make_request(rng: &mut Rng, screen: &PoolScreen) -> Request {
    // Struct fields are evaluated in the order written, which is the order the other languages draw in.
    Request {
        id: format!("{:08x}-{:08x}", rng.next_u32(), rng.next_u32()),
        received_us: 0,
        test: rng.below(10) == 0,
        screen: Screen {
            code: screen.code.clone(),
            place: PLACES[rng.below(PLACES.len() as u32) as usize].into(),
            lat_micro: (screen.lat * 1_000_000.0).floor() as i64,
            lon_micro: (screen.lon * 1_000_000.0).floor() as i64,
            width: screen.width.into(),
            height: screen.height.into(),
            token: repeat(16, |_| rng.below(256) as u8),
        },
        spots: repeat(1 + rng.below(3), |n| make_spot(rng, u64::from(n + 1))),
        blocked_categories: repeat(rng.below(20), |_| u64::from(rng.below(1000))),
        blocked_domains: repeat(rng.below(6), |_| format!("brand{}.example", rng.below(500))),
    }
}

fn make_trace(rng: &mut Rng) -> Trace {
    Trace {
        session: (rng.float() * (1u64 << 52) as f64).floor() as u64,
        shard: rng.below(64),
        origin: format!("edge-{}", rng.below(40)),
    }
}

fn hash_request(hash: &mut Hash, request: &Request, with_text: bool) {
    let screen = &request.screen;
    hash.add_float(request.received_us as f64);
    hash.add(request.test.into());
    hash.add_int(screen.lat_micro);
    hash.add_int(screen.lon_micro);
    hash.add(screen.width as u32);
    hash.add(screen.height as u32);
    hash.add(request.spots.len() as u32);
    for spot in &request.spots {
        hash.add(spot.id as u32);
        hash.add_float(spot.floor);
        hash.add_float(spot.impressions);
        hash.add(spot.durations_ms.len() as u32);
        for &duration in &spot.durations_ms {
            hash.add(duration as u32);
        }
        hash.add(spot.deals.len() as u32);
        for deal in &spot.deals {
            hash.add_float(deal.price);
            hash.add_float(deal.balance_micros as f64);
            if with_text {
                hash.add_string(&deal.id);
            }
        }
    }
    hash.add(request.blocked_categories.len() as u32);
    for &category in &request.blocked_categories {
        hash.add(category as u32);
    }
    hash.add(request.blocked_domains.len() as u32);
    if with_text {
        for text in [&request.id, &screen.code, &screen.place].into_iter().chain(&request.blocked_domains) {
            hash.add_string(text);
        }
        hash.add_bytes(&screen.token);
    }
}

fn main() {
    let mut setup = Rng::new(1);
    let mut inputs: Vec<(Request, Trace)> = make_pool(REQUESTS, 1)
        .iter()
        .map(|screen| {
            let request = make_request(&mut setup, screen);
            (request, make_trace(&mut setup))
        })
        .collect();

    run(|i| {
        let mut rng = Rng::new(i);
        let start = rng.below(REQUESTS);
        let mut hash = Hash::default();
        for k in 0..PER_ITERATION {
            let (request, trace) = &mut inputs[((start + k) % REQUESTS) as usize];
            request.received_us = NOW_US + 60_000_000 * u64::from(i) + 1000 * u64::from(k);
            let mut bytes = encode(request, trace);
            hash.add(bytes.len() as u32);
            if k % 32 == 31 {
                let at = rng.below(bytes.len() as u32) as usize;
                bytes[at] = rng.below(256) as u8;
            }
            match decode(&bytes) {
                Ok(decoded) => {
                    hash.add(0);
                    hash_request(&mut hash, &decoded, i % 8 == 7);
                }
                Err(fault) => hash.add(fault as u32),
            }
        }
        hash.value()
    });
}
