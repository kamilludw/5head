use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};
use std::error::Error;
use std::fmt::{self, Write};

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Status {
    Ok,
    Failed,
    Skipped,
}

impl Status {
    const ALL: [Status; 3] = [Status::Ok, Status::Failed, Status::Skipped];

    fn name(self) -> &'static str {
        match self {
            Status::Ok => "ok",
            Status::Failed => "failed",
            Status::Skipped => "skipped",
        }
    }
}

struct Play<'a> {
    hour: usize,
    screen: &'a str,
    campaign: &'a str,
    shown_ms: u64,
    load_ms: u64,
    status: Status,
}

impl<'a> Play<'a> {
    fn parse(line: &'a str) -> Option<Self> {
        let fields: Vec<&str> = line.split(' ').collect();
        let [time, screen, campaign, shown, load, status] = fields[..] else { return None };
        if time.len() != 24 {
            return None;
        }
        Some(Self {
            hour: time.get(11..13)?.parse().ok().filter(|&hour| hour < 24)?,
            screen,
            campaign,
            shown_ms: shown.parse().ok()?,
            load_ms: load.parse().ok()?,
            status: Status::ALL.into_iter().find(|known| known.name() == status)?,
        })
    }
}

#[derive(Default)]
struct ScreenStats {
    plays: u64,
    failed: u64,
    shown_ms: u64,
}

#[derive(Default)]
struct CampaignStats<'a> {
    plays: u64,
    shown_ms: u64,
    screens: HashSet<&'a str>,
}

#[derive(Default)]
struct Summary<'a> {
    lines: u64,
    unreadable: u64,
    statuses: HashMap<Status, u64>,
    plays_per_hour: [u64; 24],
    loads_ms: Vec<u64>,
    screens: HashMap<&'a str, ScreenStats>,
    campaigns: HashMap<&'a str, CampaignStats<'a>>,
}

impl<'a> Summary<'a> {
    fn add(&mut self, line: &'a str) {
        self.lines += 1;
        let Some(play) = Play::parse(line) else {
            self.unreadable += 1;
            return;
        };
        *self.statuses.entry(play.status).or_default() += 1;
        self.plays_per_hour[play.hour] += 1;
        self.loads_ms.push(play.load_ms);

        let screen = self.screens.entry(play.screen).or_default();
        screen.plays += 1;
        screen.shown_ms += play.shown_ms;
        if play.status == Status::Failed {
            screen.failed += 1;
        }

        let campaign = self.campaigns.entry(play.campaign).or_default();
        campaign.plays += 1;
        campaign.shown_ms += play.shown_ms;
        campaign.screens.insert(play.screen);
    }

    fn report(mut self) -> Result<String, fmt::Error> {
        let mut out = String::new();
        let plays = self.lines - self.unreadable;
        let [lines, readable, unreadable] = [self.lines, plays, self.unreadable].map(format_count);
        writeln!(out, "{lines} lines, {readable} plays, {unreadable} unreadable")?;
        let counts = Status::ALL.map(|status| {
            let count = self.statuses.get(&status).copied().unwrap_or_default();
            format!("{} {}", status.name(), format_count(count))
        });
        writeln!(out, "{}", counts.join(", "))?;

        self.loads_ms.sort_unstable();
        let percentiles = [50, 90, 95, 99, 100].map(|p| {
            let rank = (p * plays).div_ceil(100) as usize;
            let load_ms = rank.checked_sub(1).map_or(0, |at| self.loads_ms[at]);
            format!("p{p} {load_ms}")
        });
        writeln!(out, "load time in ms: {}", percentiles.join(", "))?;

        writeln!(out, "\nPlays per hour")?;
        let busiest = self.plays_per_hour.into_iter().fold(1, u64::max);
        for (hour, count) in self.plays_per_hour.into_iter().enumerate() {
            let bar = "#".repeat((count * 40 / busiest) as usize);
            writeln!(out, "  {hour:02} {:>7} {bar}", format_count(count))?;
        }

        let mut by_screen: Vec<(&str, ScreenStats)> = self.screens.into_iter().collect();
        let total_shown_ms = by_screen.iter().map(|(_, stats)| stats.shown_ms).sum();
        by_screen.sort_unstable_by_key(|&(screen, ref stats)| (Reverse(stats.shown_ms), screen));
        writeln!(out, "\nTop screens of {}", by_screen.len())?;
        for (screen, stats) in by_screen.iter().take(10) {
            let (plays, shown) = (format_count(stats.plays), format_duration(stats.shown_ms));
            let share = format_percent(stats.shown_ms, total_shown_ms);
            writeln!(out, "  {screen:<12} {plays:>7} plays {shown:>10} {share:>6}")?;
        }

        let mut by_campaign: Vec<(&str, CampaignStats)> = self.campaigns.into_iter().collect();
        by_campaign.sort_unstable_by_key(|&(campaign, ref stats)| (Reverse(stats.shown_ms), campaign));
        writeln!(out, "\nTop campaigns of {}", by_campaign.len())?;
        for (campaign, stats) in by_campaign.iter().take(10) {
            let (plays, shown) = (format_count(stats.plays), format_duration(stats.shown_ms));
            let share = format_percent(stats.shown_ms, total_shown_ms);
            let screens = stats.screens.len();
            writeln!(out, "  {campaign:<12} {plays:>7} plays {shown:>10} {share:>6} on {screens} screens")?;
        }

        let mut worst = by_screen;
        worst.retain(|(_, stats)| stats.plays >= 100);
        worst.sort_unstable_by(|(a_screen, a), (b_screen, b)| {
            (b.failed * a.plays).cmp(&(a.failed * b.plays)).then_with(|| a_screen.cmp(b_screen))
        });
        writeln!(out, "\nLeast reliable screens")?;
        for (screen, stats) in worst.iter().take(10) {
            let (failed, plays) = (format_count(stats.failed), format_count(stats.plays));
            let rate = format_percent(stats.failed, stats.plays);
            writeln!(out, "  {screen:<12} {failed:>7} of {plays} failed, {rate}")?;
        }
        Ok(out)
    }
}

fn format_count(n: u64) -> String {
    let mut rest = n.to_string();
    let mut groups = String::new();
    while rest.len() > 3 {
        let group = rest.split_off(rest.len() - 3);
        groups = format!(",{group}{groups}");
    }
    rest + &groups
}

fn format_duration(ms: u64) -> String {
    let seconds = ms / 1000;
    format!("{}:{:02}:{:02}", seconds / 3600, seconds / 60 % 60, seconds % 60)
}

/// One decimal, rounded half up.
fn format_percent(part: u64, whole: u64) -> String {
    let tenths = (part * 2000 + whole) / (whole * 2);
    format!("{}.{}%", tenths / 10, tenths % 10)
}

fn main() -> Result<(), Box<dyn Error>> {
    let path = std::env::args().nth(1).ok_or("usage: cli-log <file>")?;
    let text = std::fs::read_to_string(path)?;
    let mut summary = Summary::default();
    for line in text.lines() {
        summary.add(line);
    }
    print!("{}", summary.report()?);
    Ok(())
}
