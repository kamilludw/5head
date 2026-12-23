use std::cmp::Ordering;
use std::collections::{BinaryHeap, HashMap, HashSet};

use lib::math::ln;
use lib::{Hash, Rng, run};

const WORDS: usize = 20_000;
const TEXTS: usize = 30_000;
const LIVE: usize = 20_000;
const K1: f64 = 1.2;
const B: f64 = 0.75;
#[rustfmt::skip]
const SYLLABLES: [&str; 24] = [
    "ba", "cor", "den", "el", "fi", "gra", "hu", "in", "jo", "kel", "li", "mon",
    "ne", "or", "pa", "qui", "ra", "sto", "ti", "ul", "ver", "wa", "xe", "zo",
];
const SEPARATORS: [&str; 16] = [" ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", ", ", ". ", "-"];

struct Posting {
    doc: u32,
    count: u32,
}

struct SearchResult {
    doc: u32,
    score: f64,
}

/// The best result is the least, so that sorting puts it first and a max-heap has the worst on top.
impl Ord for SearchResult {
    fn cmp(&self, other: &Self) -> Ordering {
        other.score.total_cmp(&self.score).then(self.doc.cmp(&other.doc))
    }
}

impl PartialOrd for SearchResult {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl PartialEq for SearchResult {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other).is_eq()
    }
}

impl Eq for SearchResult {}

/// The words of a text that is already in lower case.
fn tokens(lower: &str) -> impl Iterator<Item = &str> {
    lower.split(|c: char| !c.is_ascii_lowercase() && !c.is_ascii_digit()).filter(|token| !token.is_empty())
}

#[derive(Default)]
struct Index {
    total_length: u32,
    postings: HashMap<String, Vec<Posting>>,
    lengths: HashMap<u32, u32>,
}

impl Index {
    /// `doc` must be higher than any before it.
    fn add(&mut self, doc: u32, text: &str) {
        let lower = text.to_lowercase();
        let mut length = 0;
        let mut counts: HashMap<&str, u32> = HashMap::new();
        for token in tokens(&lower) {
            *counts.entry(token).or_default() += 1;
            length += 1;
        }
        for (term, count) in counts {
            let posting = Posting { doc, count };
            match self.postings.get_mut(term) {
                Some(list) => list.push(posting),
                None => {
                    self.postings.insert(term.to_owned(), vec![posting]);
                }
            }
        }
        self.lengths.insert(doc, length);
        self.total_length += length;
    }

    /// `text` must be what the document was added with.
    fn remove(&mut self, doc: u32, text: &str) {
        let lower = text.to_lowercase();
        for term in tokens(&lower).collect::<HashSet<_>>() {
            let list = self.postings.get_mut(term).expect("every term of a document is in the index");
            let at = list.partition_point(|posting| posting.doc < doc);
            list.remove(at);
            if list.is_empty() {
                self.postings.remove(term);
            }
        }
        self.total_length -= self.lengths.remove(&doc).expect("the document is in the index");
    }

    fn search(&self, query: &str, limit: usize) -> Vec<SearchResult> {
        let doc_count = self.lengths.len() as f64;
        let average = f64::from(self.total_length) / doc_count;
        let lower = query.to_lowercase();
        let mut scores: HashMap<u32, f64> = HashMap::new();
        let mut seen = HashSet::new();
        for term in tokens(&lower) {
            let Some(list) = self.postings.get(term) else { continue };
            if !seen.insert(term) {
                continue;
            }
            let df = list.len() as f64;
            let idf = ln(1.0 + (doc_count - df + 0.5) / (df + 0.5));
            for posting in list {
                let count = f64::from(posting.count);
                let norm = K1 * (1.0 - B + B * f64::from(self.lengths[&posting.doc]) / average);
                *scores.entry(posting.doc).or_default() += idf * (count * (K1 + 1.0)) / (count + norm);
            }
        }
        let mut top = BinaryHeap::with_capacity(limit);
        for (doc, score) in scores {
            let result = SearchResult { doc, score };
            if top.len() < limit {
                top.push(result);
            } else if let Some(mut worst) = top.peek_mut()
                && result < *worst
            {
                *worst = result;
            }
        }
        top.into_sorted_vec()
    }
}

fn make_words(rng: &mut Rng) -> Vec<String> {
    (0..WORDS).map(|_| (0..2 + rng.below(3)).map(|_| SYLLABLES[rng.below(24) as usize]).collect()).collect()
}

fn make_text(rng: &mut Rng, words: &[String], count: u32) -> String {
    let mut text = String::new();
    for n in 0..count {
        let u = rng.float();
        let word = &words[(u * u * u * WORDS as f64) as usize];
        if rng.below(8) == 0 {
            text += &word[..1].to_uppercase();
            text += &word[1..];
        } else {
            text += word;
        }
        if n < count - 1 {
            text += SEPARATORS[rng.below(16) as usize];
        }
    }
    text
}

fn main() {
    let words = make_words(&mut Rng::new(1));
    let mut text_rng = Rng::new(2);
    let texts: Vec<String> = (0..TEXTS)
        .map(|_| {
            let count = 20 + text_rng.below(80);
            make_text(&mut text_rng, &words, count)
        })
        .collect();
    let mut index = Index::default();
    let mut live: Vec<u32> = (0..LIVE as u32).collect();
    for &doc in &live {
        index.add(doc, &texts[doc as usize]);
    }
    let mut next_doc = LIVE as u32;

    run(|i| {
        let mut rng = Rng::new(i + 10);
        let mut hash = Hash::default();
        for _ in 0..100 {
            let slot = rng.below(LIVE as u32) as usize;
            let old = live[slot];
            index.remove(old, &texts[old as usize % TEXTS]);
            index.add(next_doc, &texts[next_doc as usize % TEXTS]);
            live[slot] = next_doc;
            next_doc += 1;
        }
        for _ in 0..60 {
            let results = index.search(&make_text(&mut rng, &words, 3), 10);
            hash.add(results.len() as u32);
            for result in results {
                hash.add(result.doc);
                hash.add_float(result.score);
            }
        }
        hash.add(index.postings.len() as u32);
        hash.add(index.total_length);
        hash.value()
    });
}
