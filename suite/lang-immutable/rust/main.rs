use std::collections::VecDeque;
use std::rc::Rc;

use lib::{Hash, Rng, run};

const CAMPAIGNS: usize = 200;
const STEPS: usize = 40_000;
const STEPS_PER_HASH: usize = 2000;
const UNDO_LIMIT: usize = 50;

/// A list that states share, of items that they share.
type List<T> = Rc<[Rc<T>]>;

#[derive(Clone)]
struct Creative {
    id: u32,
    weight: u32,
    approved: bool,
}

#[derive(Clone)]
struct LineItem {
    id: u32,
    bid_cents: u32,
    impressions: u32,
    creatives: List<Creative>,
}

#[derive(Clone)]
struct Campaign {
    id: u32,
    name: Rc<str>,
    budget_cents: u32,
    paused: bool,
    line_items: List<LineItem>,
}

struct State {
    revision: u32,
    campaigns: List<Campaign>,
}

struct LineItemPath {
    campaign: u32,
    line_item: u32,
}

struct CreativePath {
    line_item: LineItemPath,
    creative: u32,
}

enum Action {
    RenameCampaign { campaign: u32, name: Rc<str> },
    SetBudget { campaign: u32, budget_cents: u32 },
    SetPaused { campaign: u32, paused: bool },
    AddLineItem { campaign: u32, line_item: LineItem },
    RemoveLineItem(LineItemPath),
    SetBid { at: LineItemPath, bid_cents: u32 },
    Deliver { at: LineItemPath, impressions: u32 },
    AddCreative { at: LineItemPath, creative: Creative },
    RemoveCreative(CreativePath),
    SetWeight { at: CreativePath, weight: u32 },
    Approve(CreativePath),
}

trait Entry {
    fn id(&self) -> u32;
}

impl Entry for Creative {
    fn id(&self) -> u32 {
        self.id
    }
}

impl Entry for LineItem {
    fn id(&self) -> u32 {
        self.id
    }
}

impl Entry for Campaign {
    fn id(&self) -> u32 {
        self.id
    }
}

// From here to `reduce`, `None` stands for no effect.

fn update_by_id<T: Entry>(items: &List<T>, id: u32, update: impl FnOnce(&T) -> Option<T>) -> Option<List<T>> {
    let at = items.iter().position(|item| item.id() == id)?;
    let next = update(&items[at])?;
    let mut items = Rc::clone(items);
    // Copies the list, because the caller still holds it.
    Rc::make_mut(&mut items)[at] = Rc::new(next);
    Some(items)
}

fn add<T>(items: &List<T>, item: T) -> List<T> {
    items.iter().cloned().chain([Rc::new(item)]).collect()
}

fn remove_by_id<T: Entry>(items: &List<T>, id: u32) -> Option<List<T>> {
    (items.len() > 1).then(|| items.iter().filter(|item| item.id() != id).cloned().collect())
}

fn update_campaign(state: &State, id: u32, update: impl FnOnce(&Campaign) -> Option<Campaign>) -> Option<State> {
    let campaigns = update_by_id(&state.campaigns, id, update)?;
    Some(State { revision: state.revision + 1, campaigns })
}

fn update_line_item(
    state: &State,
    at: &LineItemPath,
    update: impl FnOnce(&LineItem) -> Option<LineItem>,
) -> Option<State> {
    update_campaign(state, at.campaign, |campaign| {
        let line_items = update_by_id(&campaign.line_items, at.line_item, update)?;
        Some(Campaign { line_items, ..campaign.clone() })
    })
}

fn update_creative(
    state: &State,
    at: &CreativePath,
    update: impl FnOnce(&Creative) -> Option<Creative>,
) -> Option<State> {
    update_line_item(state, &at.line_item, |line_item| {
        let creatives = update_by_id(&line_item.creatives, at.creative, update)?;
        Some(LineItem { creatives, ..line_item.clone() })
    })
}

fn reduce(state: &State, action: Action) -> Option<State> {
    match action {
        Action::RenameCampaign { campaign, name } => {
            update_campaign(state, campaign, |campaign| Some(Campaign { name, ..campaign.clone() }))
        }
        Action::SetBudget { campaign, budget_cents } => {
            update_campaign(state, campaign, |campaign| Some(Campaign { budget_cents, ..campaign.clone() }))
        }
        Action::SetPaused { campaign, paused } => update_campaign(state, campaign, |campaign| {
            (campaign.paused != paused).then(|| Campaign { paused, ..campaign.clone() })
        }),
        Action::AddLineItem { campaign, line_item } => update_campaign(state, campaign, |campaign| {
            Some(Campaign { line_items: add(&campaign.line_items, line_item), ..campaign.clone() })
        }),
        Action::RemoveLineItem(at) => update_campaign(state, at.campaign, |campaign| {
            let line_items = remove_by_id(&campaign.line_items, at.line_item)?;
            Some(Campaign { line_items, ..campaign.clone() })
        }),
        Action::SetBid { at, bid_cents } => {
            update_line_item(state, &at, |line_item| Some(LineItem { bid_cents, ..line_item.clone() }))
        }
        Action::Deliver { at, impressions } => update_line_item(state, &at, |line_item| {
            Some(LineItem { impressions: line_item.impressions + impressions, ..line_item.clone() })
        }),
        Action::AddCreative { at, creative } => update_line_item(state, &at, |line_item| {
            Some(LineItem { creatives: add(&line_item.creatives, creative), ..line_item.clone() })
        }),
        Action::RemoveCreative(at) => update_line_item(state, &at.line_item, |line_item| {
            let creatives = remove_by_id(&line_item.creatives, at.creative)?;
            Some(LineItem { creatives, ..line_item.clone() })
        }),
        Action::SetWeight { at, weight } => {
            update_creative(state, &at, |creative| Some(Creative { weight, ..creative.clone() }))
        }
        Action::Approve(at) => update_creative(state, &at, |creative| {
            (!creative.approved).then(|| Creative { approved: true, ..creative.clone() })
        }),
    }
}

struct History {
    /// The oldest first.
    past: VecDeque<Rc<State>>,
    present: Rc<State>,
    /// The next to redo last.
    future: Vec<Rc<State>>,
}

impl History {
    fn dispatch(&mut self, action: Action) {
        let Some(next) = reduce(&self.present, action) else { return };
        self.past.push_back(std::mem::replace(&mut self.present, Rc::new(next)));
        if self.past.len() > UNDO_LIMIT {
            self.past.pop_front();
        }
        self.future.clear();
    }

    fn undo(&mut self) {
        if let Some(previous) = self.past.pop_back() {
            self.future.push(std::mem::replace(&mut self.present, previous));
        }
    }

    fn redo(&mut self) {
        if let Some(next) = self.future.pop() {
            self.past.push_back(std::mem::replace(&mut self.present, next));
        }
    }
}

#[derive(Clone, Default)]
struct Ids {
    last: u32,
}

impl Ids {
    fn next(&mut self) -> u32 {
        self.last += 1;
        self.last
    }
}

fn draw_first_state(rng: &mut Rng, ids: &mut Ids) -> State {
    // Struct fields are evaluated in the order written, which is the order the other languages draw in.
    let campaigns = (0..CAMPAIGNS)
        .map(|_| {
            let id = ids.next();
            let budget_cents = 1000 * (1 + rng.below(500));
            let line_items = (0..4 + rng.below(9))
                .map(|_| {
                    let id = ids.next();
                    let bid_cents = 100 + rng.below(900);
                    let creatives = (0..1 + rng.below(6))
                        .map(|_| {
                            Rc::new(Creative { id: ids.next(), weight: 1 + rng.below(10), approved: rng.below(2) == 1 })
                        })
                        .collect();
                    Rc::new(LineItem { id, bid_cents, impressions: 0, creatives })
                })
                .collect();
            Rc::new(Campaign { id, name: format!("Campaign {id}").into(), budget_cents, paused: false, line_items })
        })
        .collect();
    State { revision: 0, campaigns }
}

fn draw_creative(rng: &mut Rng, ids: &mut Ids) -> Creative {
    Creative { id: ids.next(), weight: 1 + rng.below(10), approved: false }
}

fn pick<'a, T>(rng: &mut Rng, items: &'a List<T>) -> &'a T {
    &items[rng.below(items.len() as u32) as usize]
}

fn draw_action(rng: &mut Rng, state: &State, ids: &mut Ids) -> Action {
    let campaign = pick(rng, &state.campaigns);
    let line_item = pick(rng, &campaign.line_items);
    let creative = pick(rng, &line_item.creatives).id;
    let campaign = campaign.id;
    let in_line_item = LineItemPath { campaign, line_item: line_item.id };
    match rng.below(11) {
        0 => Action::RenameCampaign { campaign, name: format!("Campaign {}", rng.below(1000)).into() },
        1 => Action::SetBudget { campaign, budget_cents: 1000 * (1 + rng.below(500)) },
        2 => Action::SetPaused { campaign, paused: rng.below(2) == 1 },
        3 => {
            let id = ids.next();
            let bid_cents = 100 + rng.below(900);
            let creatives = [Rc::new(draw_creative(rng, ids))].into();
            Action::AddLineItem { campaign, line_item: LineItem { id, bid_cents, impressions: 0, creatives } }
        }
        4 => Action::RemoveLineItem(in_line_item),
        5 => Action::SetBid { at: in_line_item, bid_cents: 100 + rng.below(900) },
        6 => Action::Deliver { at: in_line_item, impressions: 1 + rng.below(1000) },
        7 => Action::AddCreative { at: in_line_item, creative: draw_creative(rng, ids) },
        8 => Action::RemoveCreative(CreativePath { line_item: in_line_item, creative }),
        9 => Action::SetWeight { at: CreativePath { line_item: in_line_item, creative }, weight: 1 + rng.below(10) },
        _ => Action::Approve(CreativePath { line_item: in_line_item, creative }),
    }
}

fn hash_state(hash: &mut Hash, state: &State) {
    hash.add(state.revision);
    for campaign in state.campaigns.iter() {
        hash.add(campaign.id);
        hash.add_string(&campaign.name);
        hash.add(campaign.budget_cents);
        hash.add(u32::from(campaign.paused));
        hash.add(campaign.line_items.len() as u32);
        for line_item in campaign.line_items.iter() {
            hash.add(line_item.id);
            hash.add(line_item.bid_cents);
            hash.add(line_item.impressions);
            hash.add(line_item.creatives.len() as u32);
            hash.add(line_item.creatives.iter().filter(|creative| creative.approved).map(|c| c.weight).sum());
        }
    }
}

fn hash_totals(hash: &mut Hash, state: &State) {
    let budget_cents: u32 = state.campaigns.iter().map(|campaign| campaign.budget_cents).sum();
    let line_items = state.campaigns.iter().flat_map(|campaign| campaign.line_items.iter());
    hash.add(state.revision);
    hash.add(budget_cents);
    hash.add(line_items.map(|line_item| line_item.impressions).sum());
}

fn main() {
    let mut setup_ids = Ids::default();
    let first = Rc::new(draw_first_state(&mut Rng::new(5), &mut setup_ids));

    run(|i| {
        let mut rng = Rng::new(i);
        let mut ids = setup_ids.clone();
        let mut history = History { past: VecDeque::new(), present: Rc::clone(&first), future: Vec::new() };
        let mut hash = Hash::default();
        for step in 1..=STEPS {
            if rng.below(50) == 0 {
                let undos = 1 + rng.below(60);
                let redos = rng.below(undos + 1);
                for _ in 0..undos {
                    history.undo();
                }
                for _ in 0..redos {
                    history.redo();
                }
            } else {
                let action = draw_action(&mut rng, &history.present, &mut ids);
                history.dispatch(action);
            }
            if step % STEPS_PER_HASH == 0 {
                hash_state(&mut hash, &history.present);
            }
        }
        for state in &history.past {
            hash_totals(&mut hash, state);
        }
        hash.value()
    });
}
