use std::fmt::{self, Display};

use lib::pool::{CATEGORY_COUNT, COUNTRIES, Screen, TAGS, VENUES, make_pool};
use lib::{Hash, Rng, run};

const RULES: u32 = 120;
const MAX_NUMBER: i64 = 1_000_000_000;

#[derive(Clone, Copy)]
enum ErrorKind {
    UnexpectedCharacter,
    UnterminatedString,
    NumberTooLarge,
    UnexpectedToken,
    UnknownField,
    UnknownCategory,
    TypeMismatch,
}

struct RuleError {
    kind: ErrorKind,
    at: usize,
}

type Result<T> = std::result::Result<T, RuleError>;

#[derive(Clone, Copy)]
enum Token<'a> {
    Word(&'a str),
    Symbol(&'a str),
    Text(&'a str),
    Number(i64),
    End,
}

#[derive(Clone, Copy)]
enum TextField {
    Country,
    City,
    Venue,
}

#[derive(Clone, Copy)]
enum NumberField {
    Floor,
    Impressions,
    Open,
    Close,
    Width,
    Height,
}

#[derive(Clone, Copy)]
enum Comparison {
    Less,
    AtMost,
    Greater,
    AtLeast,
    Equal,
    NotEqual,
}

#[derive(Clone, Copy)]
enum Operator {
    Plus,
    Minus,
    Times,
}

enum Sum {
    Number(i64),
    Field(NumberField),
    Arithmetic { op: Operator, left: Box<Sum>, right: Box<Sum> },
}

enum Rule {
    Constant(bool),
    All(Vec<Rule>),
    Any(Vec<Rule>),
    Not(Box<Rule>),
    Compare { op: Comparison, left: Sum, right: Sum },
    Between { value: Sum, low: i64, high: i64 },
    Is { field: TextField, value: String },
    OneOf { field: TextField, values: Vec<String> },
    HasTag(String),
    Blocks(u32),
}

impl TextField {
    fn parse(word: &str) -> Option<Self> {
        match word {
            "country" => Some(Self::Country),
            "city" => Some(Self::City),
            "venue" => Some(Self::Venue),
            _ => None,
        }
    }

    fn name(self) -> &'static str {
        match self {
            Self::Country => "country",
            Self::City => "city",
            Self::Venue => "venue",
        }
    }

    fn read(self, screen: &Screen) -> &str {
        match self {
            Self::Country => &screen.country,
            Self::City => &screen.city,
            Self::Venue => &screen.venue,
        }
    }
}

impl NumberField {
    fn parse(word: &str) -> Option<Self> {
        match word {
            "floor" => Some(Self::Floor),
            "impressions" => Some(Self::Impressions),
            "open" => Some(Self::Open),
            "close" => Some(Self::Close),
            "width" => Some(Self::Width),
            "height" => Some(Self::Height),
            _ => None,
        }
    }

    fn name(self) -> &'static str {
        match self {
            Self::Floor => "floor",
            Self::Impressions => "impressions",
            Self::Open => "open",
            Self::Close => "close",
            Self::Width => "width",
            Self::Height => "height",
        }
    }

    fn read(self, screen: &Screen) -> i64 {
        i64::from(match self {
            Self::Floor => screen.floor_cents,
            Self::Impressions => screen.weekly_impressions,
            Self::Open => screen.open_hour,
            Self::Close => screen.close_hour,
            Self::Width => screen.width,
            Self::Height => screen.height,
        })
    }
}

const COMPARISONS: [&str; 6] = ["<", "<=", ">", ">=", "==", "!="];

impl Comparison {
    fn parse(symbol: &str) -> Option<Self> {
        match symbol {
            "<" => Some(Self::Less),
            "<=" => Some(Self::AtMost),
            ">" => Some(Self::Greater),
            ">=" => Some(Self::AtLeast),
            "==" => Some(Self::Equal),
            "!=" => Some(Self::NotEqual),
            _ => None,
        }
    }

    fn holds(self, a: i64, b: i64) -> bool {
        match self {
            Self::Less => a < b,
            Self::AtMost => a <= b,
            Self::Greater => a > b,
            Self::AtLeast => a >= b,
            Self::Equal => a == b,
            Self::NotEqual => a != b,
        }
    }

    fn negated(self) -> Self {
        match self {
            Self::Less => Self::AtLeast,
            Self::AtMost => Self::Greater,
            Self::Greater => Self::AtMost,
            Self::AtLeast => Self::Less,
            Self::Equal => Self::NotEqual,
            Self::NotEqual => Self::Equal,
        }
    }

    fn mirrored(self) -> Self {
        match self {
            Self::Less => Self::Greater,
            Self::AtMost => Self::AtLeast,
            Self::Greater => Self::Less,
            Self::AtLeast => Self::AtMost,
            Self::Equal | Self::NotEqual => self,
        }
    }
}

impl Operator {
    fn apply(self, a: i64, b: i64) -> i64 {
        match self {
            Self::Plus => a + b,
            Self::Minus => a - b,
            Self::Times => a * b,
        }
    }
}

/// Every token with its position, and `End` at the end.
fn lex(text: &str) -> Result<Vec<(Token<'_>, usize)>> {
    let bytes = text.as_bytes();
    let run_from = |at: usize, test: fn(&u8) -> bool| at + bytes[at..].iter().take_while(|&byte| test(byte)).count();
    let mut tokens = Vec::new();
    let mut at = 0;
    while at < bytes.len() {
        let start = at;
        let fail = |kind| Err(RuleError { kind, at: start });
        at += 1;
        let token = match bytes[start] {
            b' ' => continue,
            b'a'..=b'z' => {
                at = run_from(at, u8::is_ascii_lowercase);
                Token::Word(&text[start..at])
            }
            b'0'..=b'9' => {
                at = run_from(at, u8::is_ascii_digit);
                match text[start..at].parse() {
                    Ok(value) if value <= MAX_NUMBER => Token::Number(value),
                    _ => return fail(ErrorKind::NumberTooLarge),
                }
            }
            b'"' => {
                let Some(length) = text[at..].find('"') else { return fail(ErrorKind::UnterminatedString) };
                let content = &text[at..at + length];
                at += length + 1;
                Token::Text(content)
            }
            b'<' | b'>' | b'=' | b'!' => {
                if bytes.get(at) == Some(&b'=') {
                    at += 1;
                }
                if Comparison::parse(&text[start..at]).is_none() {
                    return fail(ErrorKind::UnexpectedCharacter);
                }
                Token::Symbol(&text[start..at])
            }
            b'(' | b')' | b',' | b'+' | b'-' | b'*' => Token::Symbol(&text[start..at]),
            _ => return fail(ErrorKind::UnexpectedCharacter),
        };
        tokens.push((token, start));
    }
    tokens.push((Token::End, at));
    Ok(tokens)
}

struct Parser<'a> {
    tokens: Vec<(Token<'a>, usize)>,
    position: usize,
}

fn parse(text: &str) -> Result<Rule> {
    let mut parser = Parser { tokens: lex(text)?, position: 0 };
    let rule = parser.any()?;
    match parser.peek() {
        Token::End => Ok(rule),
        _ => Err(parser.error(ErrorKind::UnexpectedToken)),
    }
}

impl<'a> Parser<'a> {
    fn any(&mut self) -> Result<Rule> {
        let first = self.all()?;
        let mut parts = vec![first];
        while self.accept("or") {
            parts.push(self.all()?);
        }
        Ok(if parts.len() == 1 { parts.remove(0) } else { Rule::Any(parts) })
    }

    fn all(&mut self) -> Result<Rule> {
        let first = self.unary()?;
        let mut parts = vec![first];
        while self.accept("and") {
            parts.push(self.unary()?);
        }
        Ok(if parts.len() == 1 { parts.remove(0) } else { Rule::All(parts) })
    }

    fn unary(&mut self) -> Result<Rule> {
        if self.accept("not") { Ok(Rule::Not(Box::new(self.unary()?))) } else { self.test() }
    }

    fn test(&mut self) -> Result<Rule> {
        if self.accept("(") {
            let rule = self.any()?;
            self.expect(")")?;
            return Ok(rule);
        }
        if self.accept("true") {
            return Ok(Rule::Constant(true));
        }
        if self.accept("false") {
            return Ok(Rule::Constant(false));
        }
        if self.accept("between") {
            self.expect("(")?;
            let value = self.sum()?;
            self.expect(",")?;
            let low = self.number()?;
            self.expect(",")?;
            let high = self.number()?;
            self.expect(")")?;
            return Ok(Rule::Between { value, low, high });
        }
        if self.accept("blocks") {
            self.expect("(")?;
            let unknown = self.error(ErrorKind::UnknownCategory);
            let category = u32::try_from(self.number()?).ok().filter(|&c| c < CATEGORY_COUNT).ok_or(unknown)?;
            self.expect(")")?;
            return Ok(Rule::Blocks(category));
        }
        if self.accept("tag") {
            self.expect("has")?;
            return Ok(Rule::HasTag(self.string()?));
        }
        if let Token::Word(word) = self.peek()
            && let Some(field) = TextField::parse(word)
        {
            self.position += 1;
            return self.text_test(field);
        }
        let left = self.sum()?;
        let op = self.comparison()?;
        Ok(Rule::Compare { op, left, right: self.sum()? })
    }

    fn text_test(&mut self, field: TextField) -> Result<Rule> {
        if self.accept("==") {
            return Ok(Rule::Is { field, value: self.string()? });
        }
        if self.accept("!=") {
            return Ok(Rule::Not(Box::new(Rule::Is { field, value: self.string()? })));
        }
        if matches!(self.peek(), Token::Symbol(symbol) if Comparison::parse(symbol).is_some()) {
            return Err(self.error(ErrorKind::TypeMismatch));
        }
        let negated = self.accept("not");
        self.expect("in")?;
        self.expect("(")?;
        let mut values = vec![self.string()?];
        while self.accept(",") {
            values.push(self.string()?);
        }
        self.expect(")")?;
        let rule = Rule::OneOf { field, values };
        Ok(if negated { Rule::Not(Box::new(rule)) } else { rule })
    }

    fn sum(&mut self) -> Result<Sum> {
        let mut left = self.product()?;
        loop {
            let op = if self.accept("+") {
                Operator::Plus
            } else if self.accept("-") {
                Operator::Minus
            } else {
                return Ok(left);
            };
            left = Sum::Arithmetic { op, left: Box::new(left), right: Box::new(self.product()?) };
        }
    }

    fn product(&mut self) -> Result<Sum> {
        let mut left = self.factor()?;
        while self.accept("*") {
            left = Sum::Arithmetic { op: Operator::Times, left: Box::new(left), right: Box::new(self.factor()?) };
        }
        Ok(left)
    }

    fn factor(&mut self) -> Result<Sum> {
        let Token::Word(word) = self.peek() else { return Ok(Sum::Number(self.number()?)) };
        if TextField::parse(word).is_some() {
            return Err(self.error(ErrorKind::TypeMismatch));
        }
        let field = NumberField::parse(word).ok_or(self.error(ErrorKind::UnknownField))?;
        self.position += 1;
        Ok(Sum::Field(field))
    }

    fn comparison(&mut self) -> Result<Comparison> {
        let op = match self.peek() {
            Token::Symbol(symbol) => Comparison::parse(symbol),
            _ => None,
        };
        let op = op.ok_or(self.error(ErrorKind::UnexpectedToken))?;
        self.position += 1;
        Ok(op)
    }

    fn number(&mut self) -> Result<i64> {
        let sign = if self.accept("-") { -1 } else { 1 };
        match self.peek() {
            Token::Number(value) => {
                self.position += 1;
                Ok(sign * value)
            }
            Token::Text(_) => Err(self.error(ErrorKind::TypeMismatch)),
            _ => Err(self.error(ErrorKind::UnexpectedToken)),
        }
    }

    fn string(&mut self) -> Result<String> {
        match self.peek() {
            Token::Text(text) => {
                self.position += 1;
                Ok(text.to_owned())
            }
            Token::Number(_) => Err(self.error(ErrorKind::TypeMismatch)),
            _ => Err(self.error(ErrorKind::UnexpectedToken)),
        }
    }

    fn peek(&self) -> Token<'a> {
        self.tokens[self.position].0
    }

    /// Moves past the word or symbol if it is next.
    fn accept(&mut self, text: &str) -> bool {
        let is_next = matches!(self.peek(), Token::Word(next) | Token::Symbol(next) if next == text);
        if is_next {
            self.position += 1;
        }
        is_next
    }

    fn expect(&mut self, text: &str) -> Result<()> {
        if self.accept(text) { Ok(()) } else { Err(self.error(ErrorKind::UnexpectedToken)) }
    }

    /// An error at the next token.
    fn error(&self, kind: ErrorKind) -> RuleError {
        RuleError { kind, at: self.tokens[self.position].1 }
    }
}

impl Sum {
    fn simplify(self) -> Self {
        let Self::Arithmetic { op, left, right } = self else { return self };
        match (left.simplify(), right.simplify()) {
            (Self::Number(a), Self::Number(b)) => Self::Number(op.apply(a, b)),
            (left, right) => Self::Arithmetic { op, left: Box::new(left), right: Box::new(right) },
        }
    }

    fn value(&self, screen: &Screen) -> i64 {
        match self {
            Self::Number(value) => *value,
            Self::Field(field) => field.read(screen),
            Self::Arithmetic { op, left, right } => op.apply(left.value(screen), right.value(screen)),
        }
    }
}

impl Rule {
    fn simplify(self) -> Self {
        match self {
            Self::All(parts) => simplify_parts(parts, true),
            Self::Any(parts) => simplify_parts(parts, false),
            Self::Not(part) => match part.simplify() {
                Self::Constant(value) => Self::Constant(!value),
                Self::Not(part) => *part,
                Self::Compare { op, left, right } => Self::Compare { op: op.negated(), left, right },
                part => Self::Not(Box::new(part)),
            },
            Self::Compare { op, left, right } => match (left.simplify(), right.simplify()) {
                (Sum::Number(a), Sum::Number(b)) => Self::Constant(op.holds(a, b)),
                (left @ Sum::Number(_), right) => Self::Compare { op: op.mirrored(), left: right, right: left },
                (left, right) => Self::Compare { op, left, right },
            },
            Self::Between { low, high, .. } if low > high => Self::Constant(false),
            Self::Between { value, low, high } => match value.simplify() {
                Sum::Number(value) => Self::Constant((low..=high).contains(&value)),
                value => Self::Between { value, low, high },
            },
            Self::OneOf { field, mut values } => {
                values.sort_unstable();
                values.dedup();
                if values.len() == 1 {
                    return Self::Is { field, value: values.remove(0) };
                }
                Self::OneOf { field, values }
            }
            Self::Constant(_) | Self::Is { .. } | Self::HasTag(_) | Self::Blocks(_) => self,
        }
    }

    fn matches(&self, screen: &Screen) -> bool {
        match self {
            Self::Constant(value) => *value,
            Self::All(parts) => parts.iter().all(|part| part.matches(screen)),
            Self::Any(parts) => parts.iter().any(|part| part.matches(screen)),
            Self::Not(part) => !part.matches(screen),
            Self::Compare { op, left, right } => op.holds(left.value(screen), right.value(screen)),
            Self::Between { value, low, high } => (*low..=*high).contains(&value.value(screen)),
            Self::Is { field, value } => field.read(screen) == value,
            Self::OneOf { field, values } => {
                let text = field.read(screen);
                values.iter().any(|value| value == text)
            }
            Self::HasTag(tag) => screen.tags.contains(tag),
            Self::Blocks(category) => (screen.blocked_categories >> category) & 1 == 1,
        }
    }
}

/// For a `Rule::All` if `neutral` is true, else for a `Rule::Any`.
fn simplify_parts(parts: Vec<Rule>, neutral: bool) -> Rule {
    let mut kept = Vec::new();
    for part in parts {
        match part.simplify() {
            Rule::All(nested) if neutral => kept.extend(nested),
            Rule::Any(nested) if !neutral => kept.extend(nested),
            Rule::Constant(value) if value == neutral => {}
            Rule::Constant(value) => return Rule::Constant(value),
            part => kept.push(part),
        }
    }
    match kept.len() {
        0 => Rule::Constant(neutral),
        1 => kept.remove(0),
        _ if neutral => Rule::All(kept),
        _ => Rule::Any(kept),
    }
}

impl Display for Sum {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Self::Number(value) => write!(f, "{value}"),
            Self::Field(field) => f.write_str(field.name()),
            Self::Arithmetic { op, left, right } => {
                let symbol = match op {
                    Operator::Plus => '+',
                    Operator::Minus => '-',
                    Operator::Times => '*',
                };
                write!(f, "{left} {symbol} {right}")
            }
        }
    }
}

impl Display for Rule {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Self::Constant(value) => write!(f, "{value}"),
            Self::All(parts) => {
                for (i, part) in parts.iter().enumerate() {
                    f.write_str(if i == 0 { "" } else { " and " })?;
                    match part {
                        Self::Any(_) => write!(f, "({part})")?,
                        _ => write!(f, "{part}")?,
                    }
                }
                Ok(())
            }
            Self::Any(parts) => {
                for (i, part) in parts.iter().enumerate() {
                    f.write_str(if i == 0 { "" } else { " or " })?;
                    write!(f, "{part}")?;
                }
                Ok(())
            }
            Self::Not(part) => match **part {
                Self::All(_) | Self::Any(_) => write!(f, "not ({part})"),
                _ => write!(f, "not {part}"),
            },
            Self::Compare { op, left, right } => write!(f, "{left} {} {right}", COMPARISONS[*op as usize]),
            Self::Between { value, low, high } => write!(f, "between({value}, {low}, {high})"),
            Self::Is { field, value } => write!(f, "{} == \"{value}\"", field.name()),
            Self::OneOf { field, values } => write!(f, "{} in (\"{}\")", field.name(), values.join("\", \"")),
            Self::HasTag(tag) => write!(f, "tag has \"{tag}\""),
            Self::Blocks(category) => write!(f, "blocks({category})"),
        }
    }
}

fn draw_list(rng: &mut Rng, from: &[&str]) -> String {
    let items: Vec<String> =
        (0..1 + rng.below(5)).map(|_| format!("\"{}\"", from[rng.below(from.len() as u32) as usize])).collect();
    items.join(", ")
}

fn draw_test(rng: &mut Rng) -> String {
    let op = COMPARISONS[rng.below(6) as usize];
    match rng.below(12) {
        0 => format!("country in ({})", draw_list(rng, &COUNTRIES)),
        1 => format!("country not in ({})", draw_list(rng, &COUNTRIES)),
        2 => format!("venue in ({})", draw_list(rng, &VENUES)),
        3 => {
            let op = if rng.below(2) == 0 { "==" } else { "!=" };
            format!("venue {op} \"{}\"", VENUES[rng.below(16) as usize])
        }
        4 => format!("tag has \"{}\"", TAGS[rng.below(32) as usize]),
        5 => format!("floor {op} {}", 50 + rng.below(1950)),
        6 => format!("{} {op} impressions", rng.below(200_000)),
        7 => {
            let low = rng.below(9) as i32;
            format!("between(open, {low}, {})", low - 1 + rng.below(6) as i32)
        }
        8 => format!("blocks({})", rng.below(24)),
        9 => format!("width * height {op} {} * 1000000", 1 + rng.below(8)),
        10 => format!("close - open {op} {} + {}", 10 + rng.below(8), rng.below(5)),
        _ if rng.below(2) == 0 => "true".into(),
        _ => format!("{} * 2 {op} {} - {}", rng.below(9), rng.below(9), rng.below(9)),
    }
}

/// Parts go without brackets half of the time, which leaves their grouping to precedence.
fn draw_rule(rng: &mut Rng, depth: u32) -> String {
    if depth == 0 || rng.below(5) == 0 {
        return draw_test(rng);
    }
    let draw_part = |rng: &mut Rng| {
        let part = draw_rule(rng, depth - 1);
        if rng.below(2) == 0 { format!("({part})") } else { part }
    };
    let kind = rng.below(5);
    if kind == 0 {
        return format!("not {}", draw_part(rng));
    }
    let parts: Vec<String> = (0..2 + rng.below(3)).map(|_| draw_part(rng)).collect();
    parts.join(if kind <= 2 { " and " } else { " or " })
}

const INVALID_TESTS: [&str; 6] =
    ["floor == \"GB\"", "country < 5", "venue == 5", "country * 2 > 5", "blocks(24)", "floor < 1000000001"];

fn damage(rng: &mut Rng, text: &str) -> String {
    let kind = rng.below(3);
    let (before, after) = text.split_at(rng.below(text.len() as u32) as usize);
    match kind {
        0 => before.into(),
        1 => format!("{before}{}{after}", b"\"(),<$&x9"[rng.below(9) as usize] as char),
        _ => format!("{text} and {}", INVALID_TESTS[rng.below(INVALID_TESTS.len() as u32) as usize]),
    }
}

fn main() {
    let pool = make_pool(6_000, 6);

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..RULES {
            let mut text = draw_rule(&mut rng, 3);
            if rng.below(8) == 0 {
                text = damage(&mut rng, &text);
            }
            let rule = match parse(&text) {
                Ok(rule) => rule.simplify(),
                Err(error) => {
                    hash.add(error.kind as u32);
                    hash.add(error.at as u32);
                    continue;
                }
            };
            let mut count = 0;
            let mut id_sum = 0;
            for screen in pool.iter().filter(|screen| rule.matches(screen)) {
                count += 1;
                id_sum += screen.id;
            }
            hash.add_string(&rule.to_string());
            hash.add(count);
            hash.add(id_sum);
        }
        hash.value()
    });
}
