use std::collections::HashMap;

use lib::pool::{Screen, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

const SCREENS: u32 = 8000;
const BLOCKS: [&str; 6] = ["00-04", "04-08", "08-12", "12-16", "16-20", "20-24"];
const BLOCK_HOURS: usize = 4;
const COMBINATIONS: usize = 16;

/// One screen in one block of hours.
struct Cell {
    country: String,
    venue: String,
    size: String,
    block: &'static str,
    floor_cents: u32,
    impressions: u64,
}

struct Sale<'a> {
    cell: &'a Cell,
    sold: u64,
    revenue_cents: u64,
}

#[derive(Default)]
struct Group {
    cells: u32,
    impressions: u64,
    sold: u64,
    revenue_cents: u64,
    highest_floor: u32,
}

struct Line {
    key: String,
    group: Group,
    fill: f64,
    per_thousand: f64,
    running_share: f64,
}

fn to_cells(screen: &Screen) -> Vec<Cell> {
    let mut totals = [0; BLOCKS.len()];
    for (hour, &impressions) in hourly_impressions(screen).iter().enumerate() {
        totals[hour % 24 / BLOCK_HOURS] += impressions as u64;
    }
    BLOCKS
        .into_iter()
        .zip(totals)
        .filter(|&(_, impressions)| impressions > 0)
        .map(|(block, impressions)| Cell {
            country: screen.country.clone(),
            venue: screen.venue.clone(),
            size: format!("{}x{}", screen.width, screen.height),
            block,
            floor_cents: screen.floor_cents,
            impressions,
        })
        .collect()
}

fn sell<'a>(rng: &mut Rng, cells: &'a [Cell]) -> Vec<Sale<'a>> {
    let max_floor = 800 + rng.below(1200);
    let busy = 20 + rng.below(60);
    cells
        .iter()
        .filter(|cell| cell.floor_cents <= max_floor)
        .map(|cell| {
            let share = (busy + rng.below(41)).min(100);
            let sold = cell.impressions * u64::from(share) / 100;
            Sale { cell, sold, revenue_cents: sold * u64::from(cell.floor_cents) / 1000 }
        })
        .collect()
}

impl Cell {
    /// The group the cell belongs to in the combination `mask`.
    fn key(&self, mask: usize) -> String {
        let parts = [&self.country, &self.venue, &self.size, self.block];
        let kept: [&str; 4] = std::array::from_fn(|n| if mask & (8 >> n) != 0 { parts[n] } else { "*" });
        kept.join("|")
    }
}

/// One map of groups per combination.
fn roll_up(sales: &[Sale]) -> Vec<HashMap<String, Group>> {
    let mut cube: Vec<HashMap<String, Group>> = (0..COMBINATIONS).map(|_| HashMap::new()).collect();
    for Sale { cell, sold, revenue_cents } in sales {
        for (mask, groups) in cube.iter_mut().enumerate() {
            let group = groups.entry(cell.key(mask)).or_default();
            group.cells += 1;
            group.impressions += cell.impressions;
            group.sold += sold;
            group.revenue_cents += revenue_cents;
            group.highest_floor = group.highest_floor.max(cell.floor_cents);
        }
    }
    cube
}

fn report(cube: Vec<HashMap<String, Group>>) -> Vec<Line> {
    let mut lines = Vec::new();
    for groups in cube {
        let mut sorted: Vec<(String, Group)> = groups.into_iter().collect();
        sorted.sort_unstable_by(|(key_a, a), (key_b, b)| {
            b.revenue_cents.cmp(&a.revenue_cents).then_with(|| key_a.cmp(key_b))
        });
        let total: u64 = sorted.iter().map(|(_, group)| group.revenue_cents).sum();
        let mut running = 0;
        lines.extend(sorted.into_iter().map(|(key, group)| {
            running += group.revenue_cents;
            Line {
                key,
                fill: group.sold as f64 / group.impressions as f64,
                per_thousand: if group.sold == 0 {
                    0.0
                } else {
                    (group.revenue_cents * 1000) as f64 / group.sold as f64
                },
                running_share: if total == 0 { 0.0 } else { running as f64 / total as f64 },
                group,
            }
        }));
    }
    lines
}

fn main() {
    let cells: Vec<Cell> = make_pool(SCREENS, 9).iter().flat_map(to_cells).collect();

    run(|i| {
        let lines = report(roll_up(&sell(&mut Rng::new(i), &cells)));
        let mut hash = Hash::default();
        hash.add(lines.len() as u32);
        for Line { key, group, fill, per_thousand, running_share } in &lines {
            hash.add_string(key);
            hash.add(group.cells);
            hash.add_int(group.impressions as i64);
            hash.add_int(group.sold as i64);
            hash.add_int(group.revenue_cents as i64);
            hash.add(group.highest_floor);
            hash.add_float(*fill);
            hash.add_float(*per_thousand);
            hash.add_float(*running_share);
        }
        hash.value()
    });
}
