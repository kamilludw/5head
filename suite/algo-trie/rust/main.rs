use std::cmp::Reverse;
use std::collections::HashMap;

use lib::{Hash, Rng, run};

const NAMES: u32 = 100_000;
const NAMES_TODAY: u32 = 2000;
const SUGGESTIONS: usize = 1000;
const LOOKUPS: usize = 4000;
const LIMIT: usize = 10;
#[rustfmt::skip]
const SYLLABLES: [&str; 24] = [
    "an", "bel", "cor", "dra", "el", "fim", "gor", "hal", "in", "jas", "kel", "lor",
    "mi", "nor", "ost", "pra", "quil", "ros", "sta", "tor", "um", "vel", "wes", "zan",
];

struct Name {
    id: u32,
    text: String,
    weight: u32,
}

impl Name {
    fn draw(rng: &mut Rng, id: u32) -> Self {
        let mut text = String::new();
        for _ in 0..3 + rng.below(2) {
            text += SYLLABLES[rng.below(SYLLABLES.len() as u32) as usize];
        }
        if rng.below(4) != 0 {
            text += &format!(" {}", 1 + rng.below(99));
        }
        let u = rng.float();
        Self { id, text, weight: (u * u * u * 1_000_000.0) as u32 }
    }

    /// The best name has the lowest.
    fn rank(&self) -> (Reverse<u32>, u32) {
        (Reverse(self.weight), self.id)
    }

    fn is_better(&self, other: &Self) -> bool {
        self.rank() < other.rank()
    }
}

fn better_of<'a>(a: Option<&'a Name>, b: &'a Name) -> &'a Name {
    a.filter(|a| a.is_better(b)).unwrap_or(b)
}

struct Node<'a> {
    children: HashMap<u8, Node<'a>>,
    /// The name that ends here.
    name: Option<&'a Name>,
    /// The best name here or below.
    best: &'a Name,
}

impl<'a> Node<'a> {
    fn new(best: &'a Name) -> Self {
        Self { children: HashMap::new(), name: None, best }
    }

    fn walk(&self, letters: &[u8]) -> Option<&Self> {
        letters.iter().try_fold(self, |node, letter| node.children.get(letter))
    }
}

/// A name, or a node that stands for all names below it.
#[derive(Clone, Copy)]
struct Candidate<'a> {
    best: &'a Name,
    node: Option<&'a Node<'a>>,
}

/// A binary heap with the best candidate on top.
#[derive(Default)]
struct CandidateHeap<'a> {
    items: Vec<Candidate<'a>>,
}

impl<'a> CandidateHeap<'a> {
    fn push(&mut self, item: Candidate<'a>) {
        let items = &mut self.items;
        let mut i = items.len();
        items.push(item);
        while i > 0 {
            let parent = (i - 1) / 2;
            if items[parent].best.is_better(item.best) {
                break;
            }
            items[i] = items[parent];
            i = parent;
        }
        items[i] = item;
    }

    fn pop(&mut self) -> Option<Candidate<'a>> {
        let last = self.items.pop()?;
        let Some(&top) = self.items.first() else { return Some(last) };
        self.sift_down(last);
        Some(top)
    }

    /// Puts `item` in the place of the top and lets it sink.
    fn sift_down(&mut self, item: Candidate<'a>) {
        let items = &mut self.items;
        let mut i = 0;
        loop {
            let mut child = 2 * i + 1;
            if child >= items.len() {
                break;
            }
            if child + 1 < items.len() && items[child + 1].best.is_better(items[child].best) {
                child += 1;
            }
            if item.best.is_better(items[child].best) {
                break;
            }
            items[i] = items[child];
            i = child;
        }
        items[i] = item;
    }
}

struct Trie<'a> {
    root: Node<'a>,
}

impl<'a> Trie<'a> {
    /// Of at least one name.
    fn new(names: &'a [Name]) -> Self {
        let mut trie = Self { root: Node::new(&names[0]) };
        for name in names {
            trie.insert(name);
        }
        trie
    }

    fn insert(&mut self, name: &'a Name) {
        let mut node = &mut self.root;
        node.best = better_of(Some(node.best), name);
        for letter in name.text.bytes() {
            node = node.children.entry(letter).or_insert_with(|| Node::new(name));
            node.best = better_of(Some(node.best), name);
        }
        node.name = Some(better_of(node.name, name));
    }

    /// The best names that start with `prefix`.
    fn suggest(&self, prefix: &str) -> Vec<&Name> {
        let mut names = Vec::new();
        let Some(start) = self.root.walk(prefix.as_bytes()) else { return names };
        let mut heap = CandidateHeap::default();
        heap.push(Candidate { best: start.best, node: Some(start) });
        while let Some(Candidate { best, node }) = heap.pop() {
            let Some(node) = node else {
                names.push(best);
                if names.len() == LIMIT {
                    break;
                }
                continue;
            };
            if let Some(name) = node.name {
                heap.push(Candidate { best: name, node: None });
            }
            for child in node.children.values() {
                heap.push(Candidate { best: child.best, node: Some(child) });
            }
        }
        names
    }

    /// The names within one edit of `query`, in no particular order.
    fn lookup(&self, query: &str) -> Vec<&Name> {
        let query = query.as_bytes();
        let mut names: Vec<&Name> = Vec::new();
        let mut add = |node: Option<&Node<'a>>| {
            if let Some(name) = node.and_then(|node| node.name)
                && !names.iter().any(|known| known.id == name.id)
            {
                names.push(name);
            }
        };
        let mut node = &self.root;
        for (at, query_letter) in query.iter().enumerate() {
            add(node.walk(&query[at + 1..]));
            for (letter, child) in &node.children {
                add(child.walk(&query[at..]));
                if letter != query_letter {
                    add(child.walk(&query[at + 1..]));
                }
            }
            let Some(next) = node.children.get(query_letter) else { return names };
            node = next;
        }
        add(Some(node));
        for child in node.children.values() {
            add(Some(child));
        }
        names
    }
}

fn misspell(rng: &mut Rng, text: &str) -> String {
    let at = rng.below(text.len() as u32) as usize;
    let kind = rng.below(3);
    let mut misspelt = text[..at].to_owned();
    if kind != 0 {
        misspelt.push((b'a' + rng.below(26) as u8) as char);
    }
    misspelt + &text[if kind == 2 { at } else { at + 1 }..]
}

fn hash_names(hash: &mut Hash, names: &[&Name]) {
    hash.add(names.len() as u32);
    for name in names {
        hash.add(name.id);
    }
}

fn main() {
    let mut setup_rng = Rng::new(1);
    let names: Vec<Name> = (0..NAMES).map(|id| Name::draw(&mut setup_rng, id)).collect();
    let index = Trie::new(&names);

    run(|i| {
        let mut rng = Rng::new(i + 2);
        let mut hash = Hash::default();
        let today: Vec<Name> = (NAMES..NAMES + NAMES_TODAY).map(|id| Name::draw(&mut rng, id)).collect();
        let today_index = Trie::new(&today);
        let draw_text = |rng: &mut Rng| {
            let is_new = rng.below(8) == 0;
            let name = if is_new { &today[rng.below(NAMES_TODAY) as usize] } else { &names[rng.below(NAMES) as usize] };
            name.text.as_str()
        };

        for _ in 0..SUGGESTIONS {
            let text = draw_text(&mut rng);
            let prefix = &text[..text.len().min(1 + rng.below(6) as usize)];
            let mut found = index.suggest(prefix);
            found.extend(today_index.suggest(prefix));
            found.sort_unstable_by_key(|name| name.rank());
            found.truncate(LIMIT);
            hash_names(&mut hash, &found);
        }
        for _ in 0..LOOKUPS {
            let text = draw_text(&mut rng);
            let mut query = misspell(&mut rng, text);
            if rng.below(4) == 0 {
                query = misspell(&mut rng, &query);
            }
            let mut found = index.lookup(&query);
            found.extend(today_index.lookup(&query));
            found.sort_unstable_by_key(|name| name.rank());
            hash_names(&mut hash, &found);
        }
        hash.value()
    });
}
