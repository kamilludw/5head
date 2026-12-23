mod log;

use std::collections::HashMap;

use lib::{Hash, Rng, run};
use regex::Regex;

use log::make_line;

const LOG_LINES: usize = 40_000;
const LINES: usize = 13_000;

struct Patterns {
    date: Regex,
    url: Regex,
    email: Regex,
    price: Regex,
    ip: Regex,
    tag: Regex,
}

#[derive(Default)]
struct HostUse {
    matches: u32,
    parameters: u32,
    path_bytes: u32,
}

#[derive(Default)]
struct Spend {
    matches: u32,
    cents: u32,
}

impl Patterns {
    fn new() -> Result<Self, regex::Error> {
        Ok(Self {
            date: Regex::new(r"([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z")?,
            url: Regex::new(r"(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\?([a-z0-9=&_-]+)")?,
            email: Regex::new(r"([a-z0-9._+-]+)@([a-z0-9-]+(?:\.[a-z0-9-]+)+)")?,
            price: Regex::new(r"(EUR|GBP|SEK) ([0-9]+)\.([0-9]{2})")?,
            ip: Regex::new(r"\b([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\b")?,
            tag: Regex::new(r"#([a-z][a-z0-9_]*)")?,
        })
    }
}

fn to_int(digits: &str) -> u32 {
    digits.parse().expect("the pattern allows digits only")
}

fn sorted<T>(map: HashMap<&str, T>) -> Vec<(&str, T)> {
    let mut entries: Vec<_> = map.into_iter().collect();
    entries.sort_unstable_by_key(|&(key, _)| key);
    entries
}

fn hash_counts(hash: &mut Hash, counts: HashMap<&str, u32>) {
    for (key, count) in sorted(counts) {
        hash.add_string(key);
        hash.add(count);
    }
}

fn scan_dates(hash: &mut Hash, pattern: &Regex, text: &str) {
    let mut months = [0; 12];
    let mut seconds = 0;
    for captures in pattern.captures_iter(text) {
        let (_, [_, month, _, hour, minute, second]) = captures.extract();
        months[to_int(month) as usize - 1] += 1;
        seconds += to_int(hour) * 3600 + to_int(minute) * 60 + to_int(second);
    }
    for count in months {
        hash.add(count);
    }
    hash.add(seconds);
}

fn scan_urls(hash: &mut Hash, pattern: &Regex, text: &str) {
    let mut hosts: HashMap<&str, HostUse> = HashMap::new();
    let mut secure = 0;
    for captures in pattern.captures_iter(text) {
        let (_, [scheme, host, path, query]) = captures.extract();
        if scheme == "https" {
            secure += 1;
        }
        let host_use = hosts.entry(host).or_default();
        host_use.matches += 1;
        host_use.parameters += query.split('&').count() as u32;
        host_use.path_bytes += path.len() as u32;
    }
    for (host, HostUse { matches, parameters, path_bytes }) in sorted(hosts) {
        hash.add_string(host);
        for n in [matches, parameters, path_bytes] {
            hash.add(n);
        }
    }
    hash.add(secure);
}

fn scan_emails(hash: &mut Hash, pattern: &Regex, text: &str) {
    let mut domains = HashMap::new();
    let mut name_bytes = 0;
    for captures in pattern.captures_iter(text) {
        let (_, [name, domain]) = captures.extract();
        *domains.entry(domain).or_default() += 1;
        name_bytes += name.len() as u32;
    }
    hash_counts(hash, domains);
    hash.add(name_bytes);
}

fn scan_prices(hash: &mut Hash, pattern: &Regex, text: &str) {
    let mut currencies: HashMap<&str, Spend> = HashMap::new();
    for captures in pattern.captures_iter(text) {
        let (_, [currency, whole, cents]) = captures.extract();
        let spend = currencies.entry(currency).or_default();
        spend.matches += 1;
        spend.cents += to_int(whole) * 100 + to_int(cents);
    }
    for (currency, Spend { matches, cents }) in sorted(currencies) {
        hash.add_string(currency);
        hash.add(matches);
        hash.add(cents);
    }
}

fn scan_ips(hash: &mut Hash, pattern: &Regex, text: &str) {
    let mut bad = 0;
    for captures in pattern.captures_iter(text) {
        let (_, groups) = captures.extract::<4>();
        let numbers = groups.map(to_int);
        if numbers.iter().any(|&n| n > 255) {
            bad += 1;
        } else {
            hash.add(numbers.iter().fold(0, |address, n| (address << 8) + n));
        }
    }
    hash.add(bad);
}

fn scan_tags(hash: &mut Hash, pattern: &Regex, text: &str) {
    let mut tags = HashMap::new();
    for captures in pattern.captures_iter(text) {
        let (_, [tag]) = captures.extract();
        *tags.entry(tag).or_default() += 1;
    }
    hash_counts(hash, tags);
}

fn main() -> Result<(), regex::Error> {
    let patterns = Patterns::new()?;
    let mut rng = Rng::new(1);
    let mut log = String::new();
    let mut starts = vec![0];
    for _ in 0..LOG_LINES {
        log.push_str(&make_line(&mut rng));
        starts.push(log.len());
    }

    run(|i| {
        let first = Rng::new(i).below((LOG_LINES - LINES) as u32 + 1) as usize;
        let text = &log[starts[first]..starts[first + LINES]];
        let mut hash = Hash::default();
        scan_dates(&mut hash, &patterns.date, text);
        scan_urls(&mut hash, &patterns.url, text);
        scan_emails(&mut hash, &patterns.email, text);
        scan_prices(&mut hash, &patterns.price, text);
        scan_ips(&mut hash, &patterns.ip, text);
        scan_tags(&mut hash, &patterns.tag, text);
        let masked = patterns.email.replace_all(text, "***@$2");
        if i % 8 == 7 {
            hash.add_bytes(masked.as_bytes());
        } else {
            hash.add(masked.len() as u32);
        }
        hash.value()
    });
    Ok(())
}
