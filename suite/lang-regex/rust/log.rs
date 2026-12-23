use lib::Rng;

const LEVELS: [&str; 4] = ["DEBUG", "INFO", "WARN", "ERROR"];
const CURRENCIES: [&str; 3] = ["EUR", "GBP", "SEK"];
const DOMAINS: [&str; 5] =
    ["ads.example", "cdn.example.net", "media-hub.example", "play.example.org", "signs.example.com"];
#[rustfmt::skip]
const WORDS: [&str; 20] = [
    "api", "arcade", "assets", "bright", "corner", "creative", "daily", "feed", "harbour", "live", "lobby", "market",
    "metro", "north", "panel", "plan", "report", "screen", "station", "v2",
];

fn pick(rng: &mut Rng, from: &[&'static str]) -> &'static str {
    from[rng.below(from.len() as u32) as usize]
}

// `format!` evaluates its arguments from left to right, which is the order of the draws.

fn make_date(rng: &mut Rng) -> String {
    format!(
        "2026-{:02}-{:02}T{:02}:{:02}:{:02}Z",
        1 + rng.below(12),
        1 + rng.below(28),
        rng.below(24),
        rng.below(60),
        rng.below(60)
    )
}

fn make_page(rng: &mut Rng) -> String {
    let scheme = if rng.below(5) == 0 { "http" } else { "https" };
    let mut page = format!("{scheme}://{}.{}", pick(rng, &WORDS), pick(rng, &DOMAINS));
    for _ in 0..1 + rng.below(3) {
        page.push('/');
        page.push_str(pick(rng, &WORDS));
    }
    page
}

fn make_url(rng: &mut Rng) -> String {
    let page = make_page(rng);
    let parameters: Vec<String> =
        (0..1 + rng.below(4)).map(|_| format!("{}={}", pick(rng, &WORDS), rng.below(1000))).collect();
    format!("{page}?{}", parameters.join("&"))
}

fn make_email(rng: &mut Rng) -> String {
    let first = pick(rng, &WORDS);
    let separator = if rng.below(2) == 0 { '.' } else { '+' };
    format!("{first}{separator}{}@{}", pick(rng, &WORDS), pick(rng, &DOMAINS))
}

fn make_price(rng: &mut Rng) -> String {
    format!("{} {}.{:02}", pick(rng, &CURRENCIES), rng.below(5000), rng.below(100))
}

fn make_ip(rng: &mut Rng) -> String {
    format!("{}.{}.{}.{}", rng.below(300), rng.below(300), rng.below(300), rng.below(300))
}

fn make_tag(rng: &mut Rng) -> String {
    format!("#{}_{}", pick(rng, &WORDS), rng.below(20))
}

fn make_text(rng: &mut Rng) -> String {
    match rng.below(8) {
        0 => format!("GET {} from {} took {} ms", make_url(rng), make_ip(rng), rng.below(900)),
        1 => format!("bid {} for {} {} {}", make_price(rng), make_ip(rng), make_tag(rng), make_tag(rng)),
        2 => format!("mail from {} to {} sent", make_email(rng), make_email(rng)),
        3 => format!("invoice {} total {} due {}", rng.below(100_000), make_price(rng), make_date(rng)),
        4 => format!(
            "player {} restarted, version 4.{}.{} build {}",
            make_ip(rng),
            rng.below(20),
            rng.below(100),
            rng.below(10_000)
        ),
        5 => format!("redirect {} to {}", make_page(rng), make_url(rng)),
        6 => format!(
            "skipped #{}, not a price: EUR {}, not an address: {}@ or 1.2.3",
            rng.below(100),
            rng.below(500),
            rng.below(1000)
        ),
        _ => format!("queue has {} entries, {} screens are waiting", rng.below(5000), rng.below(300)),
    }
}

pub fn make_line(rng: &mut Rng) -> String {
    format!("{} {} {}\n", make_date(rng), pick(rng, &LEVELS), make_text(rng))
}
