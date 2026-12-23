use std::fmt::Write;
use std::iter;

use lib::{Hash, Rng, run};

const SOURCE_SIZE: usize = 524_288;
const BLOCKS: usize = 48;
const MIN_BLOCK: u32 = 32_768;
const BLOCK_SPREAD: u32 = 65_537;

const SYMBOLS: usize = 256;
const MAX_BITS: u8 = 12;
const HEADER_SIZE: usize = SYMBOLS / 2;

// --- The tree

struct Node {
    weight: u32,
    order: usize,
    kind: Kind,
}

enum Kind {
    Leaf { symbol: usize },
    Inner { left: Box<Node>, right: Box<Node> },
}

impl Node {
    fn is_before(&self, other: &Node) -> bool {
        self.weight < other.weight || (self.weight == other.weight && self.order < other.order)
    }

    fn set_depths(&self, depth: u8, depths: &mut [u8; SYMBOLS]) {
        match &self.kind {
            Kind::Leaf { symbol } => depths[*symbol] = depth.max(1),
            Kind::Inner { left, right } => {
                left.set_depths(depth + 1, depths);
                right.set_depths(depth + 1, depths);
            }
        }
    }
}

#[derive(Default)]
struct Heap {
    nodes: Vec<Node>,
}

impl Heap {
    fn push(&mut self, node: Node) {
        self.nodes.push(node);
        let mut at = self.nodes.len() - 1;
        while at > 0 {
            let parent = (at - 1) / 2;
            if !self.nodes[at].is_before(&self.nodes[parent]) {
                return;
            }
            self.nodes.swap(at, parent);
            at = parent;
        }
    }

    fn pop(&mut self) -> Option<Node> {
        let last = self.nodes.len().checked_sub(1)?;
        self.nodes.swap(0, last);
        let least = self.nodes.pop();
        let mut at = 0;
        loop {
            let mut child = 2 * at + 1;
            if child >= last {
                return least;
            }
            if child + 1 < last && self.nodes[child + 1].is_before(&self.nodes[child]) {
                child += 1;
            }
            if !self.nodes[child].is_before(&self.nodes[at]) {
                return least;
            }
            self.nodes.swap(at, child);
            at = child;
        }
    }
}

/// `None` if nothing was counted.
fn build_tree(counts: &[u32; SYMBOLS]) -> Option<Node> {
    let mut heap = Heap::default();
    for (symbol, &weight) in counts.iter().enumerate() {
        if weight > 0 {
            heap.push(Node { weight, order: symbol, kind: Kind::Leaf { symbol } });
        }
    }
    let mut order = SYMBOLS;
    loop {
        let left = heap.pop()?;
        let Some(right) = heap.pop() else { return Some(left) };
        let weight = left.weight + right.weight;
        heap.push(Node { weight, order, kind: Kind::Inner { left: Box::new(left), right: Box::new(right) } });
        order += 1;
    }
}

fn find_lengths(mut counts: [u32; SYMBOLS]) -> [u8; SYMBOLS] {
    loop {
        let mut lengths = [0; SYMBOLS];
        if let Some(tree) = build_tree(&counts) {
            tree.set_depths(0, &mut lengths);
        }
        if lengths.iter().all(|&length| length <= MAX_BITS) {
            return lengths;
        }
        counts = counts.map(|count| count.div_ceil(2));
    }
}

fn canonical_codes(lengths: &[u8; SYMBOLS]) -> [u16; SYMBOLS] {
    let mut codes = [0; SYMBOLS];
    let mut next = 0;
    for length in 1..=MAX_BITS {
        next <<= 1;
        for (code, _) in codes.iter_mut().zip(lengths).filter(|(_, l)| **l == length) {
            *code = next;
            next += 1;
        }
    }
    codes
}

// --- The bits

fn encode(input: &[u8]) -> Vec<u8> {
    let mut counts = [0; SYMBOLS];
    for &symbol in input {
        counts[usize::from(symbol)] += 1;
    }
    let lengths = find_lengths(counts);
    let codes = canonical_codes(&lengths);

    let total_bits: u32 = counts.iter().zip(lengths).map(|(count, length)| count * u32::from(length)).sum();
    let mut output = Vec::with_capacity(HEADER_SIZE + total_bits.div_ceil(8) as usize);
    output.extend(lengths.as_chunks().0.iter().map(|[even, odd]| even << 4 | odd));

    let mut buffer = 0u32;
    let mut pending = 0;
    for &symbol in input {
        let length = lengths[usize::from(symbol)];
        buffer = buffer << length | u32::from(codes[usize::from(symbol)]);
        pending += length;
        while pending >= 8 {
            pending -= 8;
            output.push((buffer >> pending) as u8);
        }
    }
    if pending > 0 {
        output.push((buffer << (8 - pending)) as u8);
    }
    output
}

/// For every 12 bits the symbol they start with, and in the low four bits the length of its code.
fn make_table(lengths: &[u8; SYMBOLS]) -> Vec<u16> {
    let mut table = vec![0; 1 << MAX_BITS];
    for (symbol, (code, &length)) in canonical_codes(lengths).into_iter().zip(lengths).enumerate() {
        if length == 0 {
            continue;
        }
        let free = MAX_BITS - length;
        let code = usize::from(code);
        table[code << free..(code + 1) << free].fill((symbol as u16) << 4 | u16::from(length));
    }
    table
}

fn decode(packed: &[u8], original_size: usize) -> Vec<u8> {
    let (header, body) = packed.split_at(HEADER_SIZE);
    let mut lengths = [0; SYMBOLS];
    for ([even, odd], pair) in lengths.as_chunks_mut().0.iter_mut().zip(header) {
        *even = pair >> 4;
        *odd = pair & 15;
    }
    let table = make_table(&lengths);

    let mut output = Vec::with_capacity(original_size);
    let mut body = body.iter();
    let mut buffer = 0u32;
    let mut pending = 0;
    for _ in 0..original_size {
        while pending < MAX_BITS {
            buffer = buffer << 8 | body.next().map_or(0, |&byte| u32::from(byte));
            pending += 8;
        }
        let entry = table[(buffer >> (pending - MAX_BITS)) as usize & ((1 << MAX_BITS) - 1)];
        output.push((entry >> 4) as u8);
        pending -= (entry & 15) as u8;
    }
    output
}

// --- The sources

fn make_text(rng: &mut Rng) -> Vec<u8> {
    let mut text = String::new();
    while text.len() < SOURCE_SIZE {
        let hour = rng.below(24);
        let minute = rng.below(60);
        let screen = rng.below(3000);
        let campaign = rng.below(80);
        let shown = 7800 + rng.below(9000);
        writeln!(text, "{hour:02}:{minute:02} SCR-{screen:06} played cmp-{campaign:03} for {shown} ms")
            .expect("a string takes any text");
    }
    text.truncate(SOURCE_SIZE);
    text.into_bytes()
}

/// Each group of 16 values is half as common as the one before.
fn make_residual(rng: &mut Rng) -> u8 {
    let group = rng.next_u32().leading_zeros().min(15);
    (16 * group + rng.below(16)) as u8
}

fn make_mask(rng: &mut Rng) -> Vec<u8> {
    let mut mask = Vec::with_capacity(SOURCE_SIZE);
    while mask.len() < SOURCE_SIZE {
        let length = 1 + rng.below(50_000) as usize;
        let value = 255 * rng.below(2) as u8;
        mask.extend(iter::repeat_n(value, length));
    }
    mask.truncate(SOURCE_SIZE);
    mask
}

fn main() {
    let mut setup = Rng::new(1);
    let sources = [
        make_text(&mut setup),
        (0..SOURCE_SIZE).map(|_| make_residual(&mut setup)).collect(),
        (0..SOURCE_SIZE).map(|_| b"0123456789abcdef"[setup.below(16) as usize]).collect(),
        make_mask(&mut setup),
    ];

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for n in 0..BLOCKS {
            let source = &sources[rng.below(sources.len() as u32) as usize];
            let size = MIN_BLOCK + rng.below(BLOCK_SPREAD);
            let from = rng.below(SOURCE_SIZE as u32 - size) as usize;
            let block = &source[from..from + size as usize];
            let packed = encode(block);
            assert!(decode(&packed, block.len()) == block, "block {n} did not survive");
            hash.add_bytes(&packed[..HEADER_SIZE]);
            if i % 8 == 7 {
                hash.add_bytes(&packed);
            } else {
                hash.add(packed.len() as u32);
            }
        }
        hash.value()
    });
}
