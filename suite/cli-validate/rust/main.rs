use std::collections::HashSet;
use std::error::Error;

use serde_json::{Map, Value};

const DAYS_BEFORE_1970: i64 = 719_162;
const CURRENCIES: [&str; 6] = ["DKK", "EUR", "GBP", "NOK", "PLN", "SEK"];
const COUNTRIES: [&str; 10] = ["BE", "DK", "ES", "FI", "GB", "IE", "NL", "NO", "PL", "SE"];
#[rustfmt::skip]
const VENUES: [&str; 12] = [
    "airport", "bus_shelter", "cinema", "gym", "mall", "metro",
    "office", "pub", "rail", "retail", "street", "supermarket",
];
#[rustfmt::skip]
const CAMPAIGN_PROPERTIES: [&str; 11] = [
    "id", "advertiser", "start", "end", "budgetCents", "dailyCapCents",
    "maxCpmCents", "countries", "venues", "hours", "creatives",
];

type Object = Map<String, Value>;

struct Finding {
    path: String,
    message: String,
}

#[derive(Default)]
struct Campaign {
    id: Option<String>,
    days: Option<i64>,
    budget_cents: Option<i64>,
    countries: Vec<String>,
    creatives: Vec<String>,
    is_valid: bool,
}

/// Reads values out of generic JSON. A value that is missing or wrong is reported and comes back as `None`.
#[derive(Default)]
struct Reader {
    errors: Vec<Finding>,
    warnings: Vec<Finding>,
}

impl Reader {
    fn error<T>(&mut self, path: impl Into<String>, message: impl Into<String>) -> Option<T> {
        self.errors.push(Finding { path: path.into(), message: message.into() });
        None
    }

    fn warn(&mut self, path: impl Into<String>, message: impl Into<String>) {
        self.warnings.push(Finding { path: path.into(), message: message.into() });
    }

    fn object<'a>(&mut self, value: Option<&'a Value>, path: &str, properties: &[&str]) -> Option<&'a Object> {
        let Some(object) = value.and_then(Value::as_object) else {
            return self.error(path, "must be an object");
        };
        for key in object.keys() {
            if !properties.contains(&key.as_str()) {
                self.warn(format!("{path}.{key}"), "is not a known property");
            }
        }
        Some(object)
    }

    fn integer(&mut self, parent: &Object, key: &str, path: &str, min: i64, max: i64) -> Option<i64> {
        let path = format!("{path}.{key}");
        let Some(value) = parent.get(key) else {
            return self.error(path, "is missing");
        };
        let Some(number) = value.as_f64().filter(|number| number.fract() == 0.0) else {
            return self.error(path, "must be a whole number");
        };
        let number = number as i64;
        if number < min || number > max {
            return self.error(path, format!("must be from {min} to {max}, not {number}"));
        }
        Some(number)
    }

    fn text<'a>(&mut self, parent: &'a Object, key: &str, path: &str) -> Option<&'a str> {
        let path = format!("{path}.{key}");
        let Some(value) = parent.get(key) else {
            return self.error(path, "is missing");
        };
        match value.as_str() {
            Some(text) if !text.is_empty() => Some(text),
            _ => self.error(path, "must be a text that is not empty"),
        }
    }

    /// An id that is not in `taken` yet; it is added.
    fn id(&mut self, parent: &Object, path: &str, taken: &mut HashSet<String>) -> Option<String> {
        let id = self.text(parent, "id", path)?;
        if !id.chars().all(is_id_char) {
            return self.error(format!("{path}.id"), "may only have a-z, 0-9 and hyphens");
        }
        if !taken.insert(id.to_owned()) {
            self.error::<()>(format!("{path}.id"), format!("\"{id}\" is taken"));
        }
        Some(id.to_owned())
    }

    /// Days since 1970-01-01.
    fn date(&mut self, parent: &Object, key: &str, path: &str) -> Option<i64> {
        let text = self.text(parent, key, path)?;
        parse_date(text).or_else(|| self.error(format!("{path}.{key}"), format!("\"{text}\" is not a date")))
    }

    fn list<'a>(&mut self, parent: &'a Object, key: &str, path: &str) -> &'a [Value] {
        let message = match parent.get(key) {
            Some(Value::Array(list)) if !list.is_empty() => return list,
            Some(_) => "must be a list that is not empty",
            None => "is missing",
        };
        self.error::<()>(format!("{path}.{key}"), message);
        &[]
    }

    /// The entries of a list that `is_known` accepts, without repeats.
    fn names(&mut self, parent: &Object, key: &str, path: &str, is_known: impl Fn(&str) -> bool) -> Vec<String> {
        let mut names: Vec<String> = Vec::new();
        for (i, value) in self.list(parent, key, path).iter().enumerate() {
            let problem = match value.as_str() {
                None => "must be a text".to_owned(),
                Some(name) if !is_known(name) => format!("\"{name}\" is unknown"),
                Some(name) if names.iter().any(|known| known == name) => format!("\"{name}\" is there twice"),
                Some(name) => {
                    names.push(name.to_owned());
                    continue;
                }
            };
            self.error::<()>(format!("{path}.{key}[{i}]"), problem);
        }
        names
    }
}

fn is_id_char(c: char) -> bool {
    c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-'
}

/// Days since 1970-01-01, if `text` is a real date written as YYYY-MM-DD.
fn parse_date(text: &str) -> Option<i64> {
    let mut parts = text.split('-');
    let (year, month, day) = (parts.next()?, parts.next()?, parts.next()?);
    if parts.next().is_some() || (year.len(), month.len(), day.len()) != (4, 2, 2) {
        return None;
    }
    if ![year, month, day].iter().all(|part| part.chars().all(|c| c.is_ascii_digit())) {
        return None;
    }
    let (year, month, day): (i64, i64, i64) = (year.parse().ok()?, month.parse().ok()?, day.parse().ok()?);
    if !(1..=12).contains(&month) || day < 1 || day > days_in_month(year, month) {
        return None;
    }
    let days = day - 1 + (1..month).map(|m| days_in_month(year, m)).sum::<i64>();
    let past = year - 1;
    Some(days + past * 365 + past.div_euclid(4) - past.div_euclid(100) + past.div_euclid(400) - DAYS_BEFORE_1970)
}

fn days_in_month(year: i64, month: i64) -> i64 {
    match month {
        2 if (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

fn read_creative(reader: &mut Reader, value: &Value, path: &str, taken: &mut HashSet<String>) -> Option<String> {
    let creative = reader.object(Some(value), path, &["id", "width", "height", "seconds"])?;
    let id = reader.id(creative, path, taken);
    reader.integer(creative, "width", path, 1, 7680);
    reader.integer(creative, "height", path, 1, 7680);
    reader.integer(creative, "seconds", path, 5, 60);
    id
}

fn read_campaign(
    reader: &mut Reader,
    value: &Value,
    path: &str,
    taken: &mut HashSet<String>,
    creative_ids: &HashSet<String>,
) -> Campaign {
    let errors_before = reader.errors.len();
    let Some(campaign) = reader.object(Some(value), path, &CAMPAIGN_PROPERTIES) else {
        return Campaign::default();
    };
    let id = reader.id(campaign, path, taken);
    reader.text(campaign, "advertiser", path);

    let start = reader.date(campaign, "start", path);
    let end = reader.date(campaign, "end", path);
    let days = match (start, end) {
        (Some(start), Some(end)) if end < start => reader.error(format!("{path}.end"), "is before the start"),
        (Some(start), Some(end)) => Some(end - start + 1),
        _ => None,
    };

    let budget_cents = reader.integer(campaign, "budgetCents", path, 1, 1_000_000_000);
    let daily_cap_cents = reader.integer(campaign, "dailyCapCents", path, 1, budget_cents.unwrap_or(1_000_000_000));
    if let (Some(budget), Some(daily_cap), Some(days)) = (budget_cents, daily_cap_cents, days)
        && daily_cap * days < budget
    {
        let message = format!("allows only {} of {} to be spent", format_cents(daily_cap * days), format_cents(budget));
        reader.warn(format!("{path}.dailyCapCents"), message);
    }
    reader.integer(campaign, "maxCpmCents", path, 50, 10_000);

    let countries = reader.names(campaign, "countries", path, |name| COUNTRIES.contains(&name));
    reader.names(campaign, "venues", path, |name| VENUES.contains(&name));
    let hours_path = format!("{path}.hours");
    if let Some(hours) = reader.object(campaign.get("hours"), &hours_path, &["from", "to"]) {
        let from = reader.integer(hours, "from", &hours_path, 0, 23);
        reader.integer(hours, "to", &hours_path, from.unwrap_or(0) + 1, 24);
    }
    let creatives = reader.names(campaign, "creatives", path, |name| creative_ids.contains(name));
    Campaign { id, days, budget_cents, countries, creatives, is_valid: reader.errors.len() == errors_before }
}

fn format_cents(cents: i64) -> String {
    let mut whole = (cents / 100).to_string();
    let mut groups = String::new();
    while whole.len() > 3 {
        let group = whole.split_off(whole.len() - 3);
        groups = format!(",{group}{groups}");
    }
    format!("{whole}{groups}.{:02}", cents % 100)
}

fn format_findings(title: &str, findings: &[Finding]) -> String {
    let mut lines: Vec<String> =
        findings.iter().map(|Finding { path, message }| format!("  {path:<32} {message}\n")).collect();
    lines.sort_unstable();
    format!("{title} ({})\n{}\n", findings.len(), lines.concat())
}

fn format_campaign(campaign: &Campaign) -> String {
    let id = campaign.id.as_deref().unwrap_or("-");
    let days = campaign.days.map_or("-".to_owned(), |days| days.to_string());
    let budget = campaign.budget_cents.map_or("-".to_owned(), format_cents);
    let status = if campaign.is_valid { "ok" } else { "has errors" };
    format!("  {id:<24} {days:>4} {budget:>14}  {status:<10}  {}\n", campaign.countries.join(" "))
}

fn validate(config: &Value) -> String {
    let mut reader = Reader::default();
    let empty = Object::new();
    let root =
        reader.object(Some(config), "config", &["version", "currency", "creatives", "campaigns"]).unwrap_or(&empty);
    reader.integer(root, "version", "config", 1, 1);
    let currency = reader.text(root, "currency", "config").unwrap_or_default();
    if !currency.is_empty() && !CURRENCIES.contains(&currency) {
        reader.error::<()>("config.currency", format!("\"{currency}\" is unknown"));
    }

    let mut creative_ids = HashSet::new();
    let mut creatives = Vec::new();
    for (i, value) in reader.list(root, "creatives", "config").iter().enumerate() {
        creatives.push(read_creative(&mut reader, value, &format!("creatives[{i}]"), &mut creative_ids));
    }
    let mut campaign_ids = HashSet::new();
    let mut campaigns = Vec::new();
    for (i, value) in reader.list(root, "campaigns", "config").iter().enumerate() {
        let path = format!("campaigns[{i}]");
        campaigns.push(read_campaign(&mut reader, value, &path, &mut campaign_ids, &creative_ids));
    }

    let used: HashSet<&String> = campaigns.iter().flat_map(|campaign| &campaign.creatives).collect();
    for (i, id) in creatives.iter().enumerate() {
        if let Some(id) = id
            && !used.contains(id)
        {
            reader.warn(format!("creatives[{i}]"), format!("\"{id}\" is not used"));
        }
    }

    let valid: Vec<&Campaign> = campaigns.iter().filter(|campaign| campaign.is_valid).collect();
    let total: i64 = valid.iter().filter_map(|campaign| campaign.budget_cents).sum();
    let mut out = format!("{} creatives, {} campaigns\n\n", creatives.len(), campaigns.len());
    out += &format_findings("Errors", &reader.errors);
    out += &format_findings("Warnings", &reader.warnings);
    out += &format!("Campaigns\n  {:<24} days {:>14}  {:<10}  countries\n", "id", "budget", "status");
    for campaign in &campaigns {
        out += &format_campaign(campaign);
    }
    let (count, total) = (campaigns.len(), format_cents(total));
    out += &format!("\n{} of {count} campaigns are ok, with a budget of {total} {currency}\n", valid.len());
    out
}

fn main() -> Result<(), Box<dyn Error>> {
    let path = std::env::args().nth(1).ok_or("usage: cli-validate <file>")?;
    let config: Value = serde_json::from_str(&std::fs::read_to_string(path)?)?;
    print!("{}", validate(&config));
    Ok(())
}
