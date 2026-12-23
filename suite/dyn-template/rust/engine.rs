use std::borrow::Cow;
use std::collections::HashMap;
use std::fmt::Write;

#[derive(Clone)]
pub enum Value {
    Text(String),
    Int(i64),
    Bool(bool),
    List(Vec<Value>),
    Object(HashMap<&'static str, Value>),
}

#[derive(Clone, Copy)]
pub enum DateFormat {
    Day,
    Time,
    Iso,
}

pub enum Filter<'a> {
    Upper,
    Money(&'a str),
    Pad(usize),
    Date(DateFormat),
}

pub enum Node<'a> {
    Text(&'a str),
    Output { path: Vec<&'a str>, filters: Vec<Filter<'a>> },
    Each { path: Vec<&'a str>, body: Vec<Node<'a>> },
    If { path: Vec<&'a str>, yes: Vec<Node<'a>>, no: Vec<Node<'a>> },
}

pub fn parse(source: &str) -> Result<Vec<Node<'_>>, String> {
    match (Parser { rest: source }).block()? {
        (nodes, "") => Ok(nodes),
        (_, end) => Err(format!("unexpected {{{{{end}}}}}")),
    }
}

struct Parser<'a> {
    rest: &'a str,
}

impl<'a> Parser<'a> {
    /// Reads up to an `else` or closing tag and returns that tag, or "" at the end of the source.
    fn block(&mut self) -> Result<(Vec<Node<'a>>, &'a str), String> {
        let mut nodes = Vec::new();
        while let Some((text, tail)) = self.rest.split_once("{{") {
            if !text.is_empty() {
                nodes.push(Node::Text(text));
            }
            let (tag, rest) = tail.split_once("}}").ok_or_else(|| format!("unclosed tag before {tail}"))?;
            self.rest = rest;

            let tag = tag.trim();
            if tag == "else" || tag.starts_with('/') {
                return Ok((nodes, tag));
            }
            nodes.push(if let Some(path) = tag.strip_prefix("#each ") {
                Node::Each { path: parse_path(path)?, body: self.block_until("/each")? }
            } else if let Some(path) = tag.strip_prefix("#if ") {
                self.conditional(parse_path(path)?)?
            } else {
                parse_output(tag)?
            });
        }
        if !self.rest.is_empty() {
            nodes.push(Node::Text(self.rest));
            self.rest = "";
        }
        Ok((nodes, ""))
    }

    fn block_until(&mut self, closing: &str) -> Result<Vec<Node<'a>>, String> {
        let (nodes, end) = self.block()?;
        if end != closing {
            return Err(format!("expected {{{{{closing}}}}}, found {{{{{end}}}}}"));
        }
        Ok(nodes)
    }

    fn conditional(&mut self, path: Vec<&'a str>) -> Result<Node<'a>, String> {
        let (yes, end) = self.block()?;
        let no = match end {
            "/if" => Vec::new(),
            "else" => self.block_until("/if")?,
            _ => return Err(format!("expected {{{{/if}}}}, found {{{{{end}}}}}")),
        };
        Ok(Node::If { path, yes, no })
    }
}

fn parse_path(text: &str) -> Result<Vec<&str>, String> {
    let path: Vec<&str> = text.trim().split('.').collect();
    if path.contains(&"") || path[0].starts_with('#') {
        return Err(format!("bad path: {text}"));
    }
    Ok(path)
}

fn parse_output(tag: &str) -> Result<Node<'_>, String> {
    let mut parts = tag.split('|');
    let path = parse_path(parts.next().unwrap_or_default())?;
    Ok(Node::Output { path, filters: parts.map(parse_filter).collect::<Result<_, _>>()? })
}

fn parse_filter(text: &str) -> Result<Filter<'_>, String> {
    let text = text.trim();
    match text.split_once(':').unwrap_or((text, "")) {
        ("upper", _) => Ok(Filter::Upper),
        ("money", currency) => Ok(Filter::Money(currency)),
        ("pad", width) => width.parse().map(Filter::Pad).map_err(|_| format!("bad filter: {text}")),
        ("date", "day") => Ok(Filter::Date(DateFormat::Day)),
        ("date", "time") => Ok(Filter::Date(DateFormat::Time)),
        ("date", "iso") => Ok(Filter::Date(DateFormat::Iso)),
        _ => Err(format!("bad filter: {text}")),
    }
}

/// Later scopes are inner ones: they hide the names of earlier ones.
pub fn render(template: &[Node], scopes: &[&Value]) -> String {
    let mut renderer = Renderer { html: String::new(), scopes: scopes.to_vec() };
    renderer.render_all(template);
    renderer.html
}

struct Renderer<'v> {
    html: String,
    scopes: Vec<&'v Value>,
}

impl<'v> Renderer<'v> {
    fn render_all(&mut self, nodes: &[Node]) {
        for node in nodes {
            self.render(node);
        }
    }

    fn render(&mut self, node: &Node) {
        match node {
            Node::Text(text) => self.html.push_str(text),
            Node::Output { path, filters } => {
                let Some(value) = self.lookup(path) else { return };
                let mut value = Cow::Borrowed(value);
                for filter in filters {
                    value = Cow::Owned(filter.apply(&value));
                }
                push_escaped(&mut self.html, &value.text());
            }
            Node::Each { path, body } => {
                let Some(Value::List(items)) = self.lookup(path) else { return };
                for item in items {
                    self.scopes.push(item);
                    self.render_all(body);
                    self.scopes.pop();
                }
            }
            Node::If { path, yes, no } => {
                let branch = if self.lookup(path).is_some_and(Value::is_true) { yes } else { no };
                self.render_all(branch);
            }
        }
    }

    fn lookup(&self, path: &[&str]) -> Option<&'v Value> {
        let (first, rest) = path.split_first()?;
        rest.iter().try_fold(self.resolve(first)?, |value, name| value.member(name))
    }

    fn resolve(&self, name: &str) -> Option<&'v Value> {
        if name == "this" {
            return self.scopes.last().copied();
        }
        self.scopes.iter().rev().find_map(|scope| scope.member(name))
    }
}

impl From<&str> for Value {
    fn from(text: &str) -> Self {
        Self::Text(text.into())
    }
}

impl From<String> for Value {
    fn from(text: String) -> Self {
        Self::Text(text)
    }
}

impl From<u32> for Value {
    fn from(n: u32) -> Self {
        Self::Int(n.into())
    }
}

impl Value {
    fn member(&self, name: &str) -> Option<&Value> {
        match self {
            Value::Object(object) => object.get(name),
            _ => None,
        }
    }

    fn is_true(&self) -> bool {
        match self {
            Value::Text(text) => !text.is_empty(),
            Value::Int(n) => *n != 0,
            Value::Bool(b) => *b,
            Value::List(items) => !items.is_empty(),
            Value::Object(_) => true,
        }
    }

    fn text(&self) -> Cow<'_, str> {
        match self {
            Value::Text(text) => text.into(),
            Value::Int(n) => n.to_string().into(),
            Value::Bool(b) => b.to_string().into(),
            Value::List(_) | Value::Object(_) => "".into(),
        }
    }
}

impl Filter<'_> {
    fn apply(&self, value: &Value) -> Value {
        Value::Text(match (self, value) {
            (Filter::Upper, _) => value.text().to_uppercase(),
            (Filter::Pad(width), _) => format!("{:0>width$}", value.text()),
            (Filter::Money(currency), Value::Int(cents)) => format_money(*cents, currency),
            (Filter::Date(format), Value::Int(at)) => format_date(*at, *format),
            _ => String::new(),
        })
    }
}

fn format_money(cents: i64, currency: &str) -> String {
    let mut out = String::new();
    if cents < 0 {
        out.push('-');
    }
    match currency {
        "EUR" => out.push('€'),
        "GBP" => out.push('£'),
        _ => {
            out.push_str(currency);
            out.push(' ');
        }
    }
    let cents = cents.unsigned_abs();
    let digits = (cents / 100).to_string();
    for (i, digit) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            out.push(',');
        }
        out.push(digit);
    }
    let _ = write!(out, ".{:02}", cents % 100);
    out
}

const WEEKDAYS: [&str; 7] = ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"];
const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

fn format_date(epoch_seconds: i64, format: DateFormat) -> String {
    let minutes = epoch_seconds / 60;
    let days = minutes / 1440;
    match format {
        DateFormat::Time => format!("{:02}:{:02}", minutes / 60 % 24, minutes % 60),
        DateFormat::Iso => {
            let (year, month, day) = civil_date(days);
            format!("{year}-{month:02}-{day:02}")
        }
        DateFormat::Day => {
            let (_, month, day) = civil_date(days);
            format!("{} {day} {}", WEEKDAYS[(days % 7) as usize], MONTHS[month as usize - 1])
        }
    }
}

/// Days since 1970 to a Gregorian year, month and day, counting years from 1 March so that the leap day comes last.
fn civil_date(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let (era, day_of_era) = (z / 146_097, z % 146_097);
    let leap_days = day_of_era / 1460 - day_of_era / 36_524 + day_of_era / 146_096;
    let year_of_era = (day_of_era - leap_days) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let m = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * m + 2) / 5 + 1;
    let year = era * 400 + year_of_era;
    if m < 10 { (year, m + 3, day) } else { (year + 1, m - 9, day) }
}

fn push_escaped(out: &mut String, text: &str) {
    let mut copied = 0;
    for (i, byte) in text.bytes().enumerate() {
        let entity = match byte {
            b'&' => "&amp;",
            b'<' => "&lt;",
            b'>' => "&gt;",
            b'"' => "&quot;",
            b'\'' => "&#39;",
            _ => continue,
        };
        out.push_str(&text[copied..i]);
        out.push_str(entity);
        copied = i + 1;
    }
    out.push_str(&text[copied..]);
}
