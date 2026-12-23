use lib::{Hash, run};

const BUFFER_BYTES: usize = 524_288;
const BLOCKS: usize = 8000;
const BLOCK_BYTES: usize = 256;
const KEYS: usize = 160_000;
const BUCKETS: usize = 64;
const IDS: usize = 500_000;
const NODES: usize = 4;

const PRIME_1: u64 = 0x9e37_79b1_85eb_ca87;
const PRIME_2: u64 = 0xc2b2_ae3d_27d4_eb4f;
const PRIME_3: u64 = 0x1656_67b1_9e37_79f9;
const PRIME_4: u64 = 0x85eb_ca77_c2b2_ae63;
const PRIME_5: u64 = 0x27d4_eb2f_1656_67c5;
const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
const FNV_PRIME: u64 = 0x100_0000_01b3;

const CLOCK_START: u64 = 1_700_000_000_000;
const CLOCK_STEPS: [i64; 4] = [-2, 1, 2, 3];
const TIME_SHIFT: u32 = 22;
const NODE_SHIFT: u32 = 12;
const NODE_MASK: u64 = 1023;
const SEQUENCE_MASK: u64 = 4095;

struct SplitMix64(u64);

impl SplitMix64 {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }
}

fn mix_lane(lane: u64, word: u64) -> u64 {
    lane.wrapping_add(word.wrapping_mul(PRIME_2)).rotate_left(31).wrapping_mul(PRIME_1)
}

fn merge_lane(hash: u64, lane: u64) -> u64 {
    (hash ^ mix_lane(0, lane)).wrapping_mul(PRIME_1).wrapping_add(PRIME_4)
}

fn xx_hash64(bytes: &[u8], seed: u64) -> u64 {
    let (stripes, rest) = bytes.as_chunks::<32>();
    let mut hash = if stripes.is_empty() {
        seed.wrapping_add(PRIME_5)
    } else {
        let mut lanes = [
            seed.wrapping_add(PRIME_1).wrapping_add(PRIME_2),
            seed.wrapping_add(PRIME_2),
            seed,
            seed.wrapping_sub(PRIME_1),
        ];
        for stripe in stripes {
            for (lane, word) in lanes.iter_mut().zip(stripe.as_chunks().0) {
                *lane = mix_lane(*lane, u64::from_le_bytes(*word));
            }
        }
        let [a, b, c, d] = lanes;
        let hash = a
            .rotate_left(1)
            .wrapping_add(b.rotate_left(7))
            .wrapping_add(c.rotate_left(12))
            .wrapping_add(d.rotate_left(18));
        lanes.into_iter().fold(hash, merge_lane)
    };
    hash = hash.wrapping_add(bytes.len() as u64);

    let (words, mut rest) = rest.as_chunks();
    for word in words {
        hash ^= mix_lane(0, u64::from_le_bytes(*word));
        hash = hash.rotate_left(27).wrapping_mul(PRIME_1).wrapping_add(PRIME_4);
    }
    if let Some((word, tail)) = rest.split_first_chunk() {
        hash ^= u64::from(u32::from_le_bytes(*word)).wrapping_mul(PRIME_1);
        hash = hash.rotate_left(23).wrapping_mul(PRIME_2).wrapping_add(PRIME_3);
        rest = tail;
    }
    for &byte in rest {
        hash ^= u64::from(byte).wrapping_mul(PRIME_5);
        hash = hash.rotate_left(11).wrapping_mul(PRIME_1);
    }

    hash = (hash ^ (hash >> 33)).wrapping_mul(PRIME_2);
    hash = (hash ^ (hash >> 29)).wrapping_mul(PRIME_3);
    hash ^ (hash >> 32)
}

fn fnv1a(bytes: &[u8]) -> u64 {
    bytes.iter().fold(FNV_OFFSET, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(FNV_PRIME))
}

/// Ids that grow with time, and never repeat for a node even if the clock goes back.
struct IdMaker {
    node: u64,
    time: u64,
    sequence: u64,
}

impl IdMaker {
    fn next(&mut self, clock: u64) -> u64 {
        if clock > self.time {
            self.time = clock;
            self.sequence = 0;
        } else if self.sequence < SEQUENCE_MASK {
            self.sequence += 1;
        } else {
            self.time += 1;
            self.sequence = 0;
        }
        self.time << TIME_SHIFT | self.node << NODE_SHIFT | self.sequence
    }
}

fn add64(hash: &mut Hash, x: u64) {
    hash.add((x >> 32) as u32);
    hash.add(x as u32);
}

fn hash_blocks(hash: &mut Hash, random: &mut SplitMix64, buffer: &[u8]) {
    let mut digest = 0;
    for _ in 0..BLOCKS {
        let word = random.next();
        let start = (word >> 32) as usize % (BUFFER_BYTES - BLOCK_BYTES);
        digest = xx_hash64(&buffer[start..][..word as usize % BLOCK_BYTES], digest);
        add64(hash, digest);
    }
}

fn count_keys(hash: &mut Hash, random: &mut SplitMix64, buffer: &[u8]) {
    let mut buckets = [0; BUCKETS];
    let mut sum = 0u64;
    for _ in 0..KEYS {
        let word = random.next();
        let start = (word >> 32) as usize % (BUFFER_BYTES - BLOCK_BYTES);
        let key = fnv1a(&buffer[start..][..8 + word as usize % 24]);
        buckets[(key >> 58) as usize] += 1;
        sum = sum.wrapping_add(key);
    }
    for count in buckets {
        hash.add(count);
    }
    add64(hash, sum);
}

fn make_ids(hash: &mut Hash, random: &mut SplitMix64) {
    let mut makers: [IdMaker; NODES] = std::array::from_fn(|node| IdMaker { node: node as u64, time: 0, sequence: 0 });
    let mut clock = CLOCK_START;
    let mut ids: Vec<u64> = (0..IDS)
        .map(|_| {
            let word = random.next();
            if word >> 51 == 0 {
                clock = clock.wrapping_add_signed(CLOCK_STEPS[(word >> 2 & 3) as usize]);
            }
            makers[(word & 3) as usize].next(clock)
        })
        .collect();
    ids.sort_unstable();

    let mut milliseconds = [0; NODES];
    let mut highest = [0; NODES];
    let mut fold = 0u64;
    for id in ids {
        fold = (fold ^ id).wrapping_mul(FNV_PRIME);
        let node = (id >> NODE_SHIFT & NODE_MASK) as usize;
        let sequence = id & SEQUENCE_MASK;
        if sequence == 0 {
            milliseconds[node] += 1;
        }
        highest[node] = highest[node].max(sequence);
    }
    add64(hash, fold);
    for (milliseconds, highest) in milliseconds.into_iter().zip(highest) {
        hash.add(milliseconds);
        hash.add(highest as u32);
    }
}

fn main() {
    run(|i| {
        let mut random = SplitMix64(u64::from(i));
        let mut buffer = vec![0; BUFFER_BYTES];
        for word in buffer.as_chunks_mut().0 {
            *word = random.next().to_le_bytes();
        }

        let mut hash = Hash::default();
        hash_blocks(&mut hash, &mut random, &buffer);
        count_keys(&mut hash, &mut random, &buffer);
        make_ids(&mut hash, &mut random);
        hash.value()
    });
}
