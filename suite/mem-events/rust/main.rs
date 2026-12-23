use std::cmp::Reverse;
use std::collections::HashMap;
use std::rc::Rc;

use lib::{Hash, Rng, run};

const SETUP_EVENTS: usize = 400_000;
const SNAPSHOT_EVERY: usize = 40_000;
const NEW_EVENTS: usize = 2000;
const REPLAYS: usize = 30;
const TOP_ACCOUNTS: usize = 5;
const SAMPLES: usize = 100;

enum Event {
    AccountOpened { account: u32, name: Rc<str>, credit_cents: i64 },
    CampaignCreated { campaign: u32, account: u32, name: Rc<str>, budget_cents: i64 },
    Deposited { account: u32, cents: i64 },
    Paused { campaign: u32 },
    Resumed { campaign: u32 },
    BudgetMoved { from: u32, to: u32, cents: i64 },
    Refunded { campaign: u32, cents: i64 },
    Played { campaign: u32, screen: u32, cents: i64, impressions: u32 },
}

struct LogEntry {
    /// In seconds.
    at: u32,
    event: Event,
}

#[derive(Clone)]
struct Account {
    id: u32,
    name: Rc<str>,
    credit_cents: i64,
    balance_cents: i64,
    spent_cents: i64,
    campaigns: Vec<u32>,
}

#[derive(Clone)]
struct Campaign {
    id: u32,
    account: u32,
    name: Rc<str>,
    budget_cents: i64,
    spent_cents: i64,
    impressions: u32,
    plays: u32,
    refused: u32,
    last_play_at: u32,
    last_screen: u32,
    paused_at: Option<u32>,
    paused_seconds: u32,
}

#[derive(Clone, Default)]
struct State {
    accounts: HashMap<u32, Account>,
    campaigns: HashMap<u32, Campaign>,
    ignored: u32,
}

impl State {
    fn account(&self, id: u32) -> &Account {
        &self.accounts[&id]
    }

    fn campaign(&self, id: u32) -> &Campaign {
        &self.campaigns[&id]
    }

    fn account_mut(&mut self, id: u32) -> &mut Account {
        self.accounts.get_mut(&id).expect("events name accounts that exist")
    }

    fn campaign_mut(&mut self, id: u32) -> &mut Campaign {
        self.campaigns.get_mut(&id).expect("events name campaigns that exist")
    }

    fn apply(&mut self, &LogEntry { at, ref event }: &LogEntry) {
        match *event {
            Event::AccountOpened { account: id, ref name, credit_cents } => {
                let name = Rc::clone(name);
                let account =
                    Account { id, name, credit_cents, balance_cents: 0, spent_cents: 0, campaigns: Vec::new() };
                self.accounts.insert(id, account);
            }
            Event::CampaignCreated { campaign: id, account, ref name, budget_cents } => {
                let campaign = Campaign {
                    id,
                    account,
                    name: Rc::clone(name),
                    budget_cents,
                    spent_cents: 0,
                    impressions: 0,
                    plays: 0,
                    refused: 0,
                    last_play_at: 0,
                    last_screen: 0,
                    paused_at: None,
                    paused_seconds: 0,
                };
                self.campaigns.insert(id, campaign);
                self.account_mut(account).campaigns.push(id);
            }
            Event::Deposited { account, cents } => self.account_mut(account).balance_cents += cents,
            Event::Paused { campaign } => {
                let campaign = self.campaign_mut(campaign);
                if campaign.paused_at.is_none() {
                    campaign.paused_at = Some(at);
                } else {
                    self.ignored += 1;
                }
            }
            Event::Resumed { campaign } => {
                let campaign = self.campaign_mut(campaign);
                match campaign.paused_at.take() {
                    Some(since) => campaign.paused_seconds += at - since,
                    None => self.ignored += 1,
                }
            }
            Event::BudgetMoved { from, to, cents } => {
                let from = self.campaign_mut(from);
                let cents = cents.min(from.budget_cents - from.spent_cents);
                from.budget_cents -= cents;
                self.campaign_mut(to).budget_cents += cents;
            }
            Event::Refunded { campaign, cents } => {
                let campaign = self.campaign_mut(campaign);
                let cents = cents.min(campaign.spent_cents);
                campaign.spent_cents -= cents;
                let account = campaign.account;
                let account = self.account_mut(account);
                account.spent_cents -= cents;
                account.balance_cents += cents;
            }
            Event::Played { campaign, screen, cents, impressions } => {
                let campaign = self.campaigns.get_mut(&campaign).expect("events name campaigns that exist");
                let account = self.accounts.get_mut(&campaign.account).expect("a campaign has an account");
                let is_over_budget = campaign.spent_cents + cents > campaign.budget_cents;
                if campaign.paused_at.is_some()
                    || is_over_budget
                    || account.balance_cents - cents < -account.credit_cents
                {
                    campaign.refused += 1;
                    return;
                }
                campaign.spent_cents += cents;
                campaign.impressions += impressions;
                campaign.plays += 1;
                campaign.last_play_at = at;
                campaign.last_screen = screen;
                account.spent_cents += cents;
                account.balance_cents -= cents;
            }
        }
    }
}

/// The state after the first `events` events.
struct Snapshot {
    events: usize,
    state: State,
}

struct EventStore {
    live: State,
    log: Vec<LogEntry>,
    snapshots: Vec<Snapshot>,
}

impl EventStore {
    fn new() -> Self {
        let empty = Snapshot { events: 0, state: State::default() };
        Self { live: State::default(), log: Vec::new(), snapshots: vec![empty] }
    }

    fn last_at(&self) -> u32 {
        self.log.last().map_or(0, |entry| entry.at)
    }

    fn append(&mut self, entry: LogEntry) {
        self.live.apply(&entry);
        self.log.push(entry);
        if self.log.len().is_multiple_of(SNAPSHOT_EVERY) {
            self.snapshots.push(Snapshot { events: self.log.len(), state: self.live.clone() });
        }
    }

    fn append_next(&mut self, rng: &mut Rng, draw: impl Fn(&mut Rng, &State) -> Event) {
        let at = self.last_at() + 1 + rng.below(20);
        let event = draw(rng, &self.live);
        self.append(LogEntry { at, event });
    }

    fn state_at(&self, time: u32) -> State {
        let end = self.log.partition_point(|entry| entry.at <= time);
        let snapshot = &self.snapshots[self.snapshots.partition_point(|snapshot| snapshot.events <= end) - 1];
        let mut state = snapshot.state.clone();
        for entry in &self.log[snapshot.events..end] {
            state.apply(entry);
        }
        state
    }
}

fn open_account(rng: &mut Rng, state: &State) -> Event {
    let account = state.accounts.len() as u32 + 1;
    Event::AccountOpened { account, name: format!("account {account}").into(), credit_cents: rng.below(50_000).into() }
}

fn create_campaign(rng: &mut Rng, state: &State) -> Event {
    let campaign = state.campaigns.len() as u32 + 1;
    Event::CampaignCreated {
        campaign,
        account: 1 + rng.below(state.accounts.len() as u32),
        name: format!("campaign {campaign}").into(),
        budget_cents: (2000 + rng.below(10_000)).into(),
    }
}

fn draw_event(rng: &mut Rng, state: &State) -> Event {
    let k = rng.below(1000);
    match k {
        0..5 => return open_account(rng, state),
        5..30 => return create_campaign(rng, state),
        30..70 => {
            let account = 1 + rng.below(state.accounts.len() as u32);
            return Event::Deposited { account, cents: (1000 + rng.below(6000)).into() };
        }
        _ => {}
    }
    let campaign = 1 + rng.below(state.campaigns.len() as u32);
    match k {
        ..80 => Event::Paused { campaign },
        80..100 => Event::Resumed { campaign },
        100..120 => {
            let siblings = &state.account(state.campaign(campaign).account).campaigns;
            let to = siblings[rng.below(siblings.len() as u32) as usize];
            Event::BudgetMoved { from: campaign, to, cents: (1 + rng.below(3000)).into() }
        }
        120..140 => Event::Refunded { campaign, cents: (1 + rng.below(500)).into() },
        _ => Event::Played {
            campaign,
            screen: 1 + rng.below(100_000),
            cents: (1 + rng.below(300)).into(),
            impressions: 1 + rng.below(200),
        },
    }
}

fn hash_state(hash: &mut Hash, state: &State, rng: &mut Rng) {
    let mut accounts: Vec<&Account> = state.accounts.values().collect();
    let (mut balance, mut spent) = (0, 0);
    for account in &accounts {
        balance += account.balance_cents;
        spent += account.spent_cents;
    }
    let (mut budget, mut impressions, mut plays, mut refused, mut paused_seconds) = (0, 0, 0, 0, 0);
    for campaign in state.campaigns.values() {
        budget += campaign.budget_cents;
        impressions += i64::from(campaign.impressions);
        plays += i64::from(campaign.plays);
        refused += i64::from(campaign.refused);
        paused_seconds += i64::from(campaign.paused_seconds);
    }
    hash.add(accounts.len() as u32);
    hash.add(state.campaigns.len() as u32);
    hash.add(state.ignored);
    for n in [balance, spent, budget, impressions, plays, refused, paused_seconds] {
        hash.add_int(n);
    }

    accounts.sort_unstable_by_key(|account| (Reverse(account.spent_cents), account.id));
    for account in accounts.iter().take(TOP_ACCOUNTS) {
        hash.add(account.id);
        hash.add_string(&account.name);
        hash.add_int(account.spent_cents);
        hash.add(account.campaigns.len() as u32);
    }
    if state.campaigns.is_empty() {
        return;
    }
    for _ in 0..SAMPLES {
        hash_campaign(hash, state.campaign(1 + rng.below(state.campaigns.len() as u32)));
    }
}

fn hash_campaign(hash: &mut Hash, c: &Campaign) {
    hash.add(c.id);
    hash.add(c.account);
    hash.add_string(&c.name);
    hash.add_int(c.budget_cents);
    hash.add_int(c.spent_cents);
    for n in [c.impressions, c.plays, c.refused, c.last_play_at, c.last_screen] {
        hash.add(n);
    }
    hash.add(c.paused_at.unwrap_or(0));
    hash.add(c.paused_seconds);
}

fn main() {
    let mut store = EventStore::new();
    let mut setup_rng = Rng::new(1);
    store.append_next(&mut setup_rng, open_account);
    store.append_next(&mut setup_rng, create_campaign);
    for _ in 2..SETUP_EVENTS {
        store.append_next(&mut setup_rng, draw_event);
    }

    run(|i| {
        let mut rng = Rng::new(i + 10);
        let mut hash = Hash::default();
        for _ in 0..NEW_EVENTS {
            store.append_next(&mut rng, draw_event);
        }
        for _ in 0..REPLAYS {
            let time = rng.below(store.last_at() + 1);
            hash_state(&mut hash, &store.state_at(time), &mut rng);
        }
        hash.value()
    });
}
