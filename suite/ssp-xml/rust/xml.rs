use std::borrow::Cow;
use std::error::Error;
use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Fault {
    Unterminated,
    Mismatch,
    Entity,
    Syntax,
    Value,
}

#[derive(Debug)]
pub struct XmlError {
    pub fault: Fault,
    pub at: usize,
}

impl fmt::Display for XmlError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:?} at {}", self.fault, self.at)
    }
}

impl Error for XmlError {}

pub type Result<T> = std::result::Result<T, XmlError>;

// --- Reading

pub struct Tag<'a> {
    pub name: &'a str,
    pub attributes: Vec<(&'a str, Cow<'a, str>)>,
}

enum Token<'a> {
    Start(Tag<'a>),
    End,
    Text(Cow<'a, str>),
    Eof,
}

fn is_name_char(char: u8) -> bool {
    char.is_ascii_alphanumeric() || matches!(char, b'-' | b'.' | b':' | b'_')
}

fn is_space(char: char) -> bool {
    matches!(char, ' ' | '\n' | '\t' | '\r')
}

/// What stands between `&` and `;`.
fn character_of(entity: &str) -> Option<char> {
    match entity {
        "amp" => Some('&'),
        "lt" => Some('<'),
        "gt" => Some('>'),
        "quot" => Some('"'),
        "apos" => Some('\''),
        _ => {
            let digits = entity.strip_prefix('#')?;
            let code = match digits.strip_prefix('x') {
                Some(hex) => u32::from_str_radix(hex, 16),
                None => digits.parse(),
            };
            char::from_u32(code.ok()?).filter(|&char| char != '\0')
        }
    }
}

/// A pull parser.
pub struct XmlReader<'a> {
    text: &'a str,
    pos: usize,
    /// The names of the open elements.
    open: Vec<&'a str>,
    /// The last tag closed itself: its end is still to come.
    self_closed: bool,
}

impl<'a> XmlReader<'a> {
    pub fn new(text: &'a str) -> Self {
        Self { text, pos: 0, open: Vec::new(), self_closed: false }
    }

    pub fn error(&self, fault: Fault) -> XmlError {
        XmlError { fault, at: self.pos }
    }

    /// The next child of the open element, which the caller must read to its end; `None` at the end of the open one.
    pub fn next_child(&mut self) -> Result<Option<Tag<'a>>> {
        loop {
            match self.next()? {
                Token::Start(tag) => return Ok(Some(tag)),
                Token::Text(_) => {}
                Token::End | Token::Eof => return Ok(None),
            }
        }
    }

    /// The text of the open element, up to its end.
    pub fn read_text(&mut self) -> Result<String> {
        let mut text = String::new();
        loop {
            match self.next()? {
                Token::Start(_) => self.skip()?,
                Token::Text(part) => text += &part,
                Token::End | Token::Eof => return Ok(text.trim().to_owned()),
            }
        }
    }

    /// Passes over the rest of the open element.
    pub fn skip(&mut self) -> Result<()> {
        while self.next_child()?.is_some() {
            self.skip()?;
        }
        Ok(())
    }

    pub fn attribute<'t>(&self, tag: &'t Tag, name: &str) -> Result<&'t str> {
        let attribute = tag.attributes.iter().find(|(key, _)| *key == name);
        attribute.map(|(_, value)| value.as_ref()).ok_or_else(|| self.error(Fault::Value))
    }

    fn rest(&self) -> &'a str {
        &self.text[self.pos..]
    }

    fn next(&mut self) -> Result<Token<'a>> {
        if self.self_closed {
            self.self_closed = false;
            self.open.pop();
            return Ok(Token::End);
        }
        while !self.rest().is_empty() {
            if !self.rest().starts_with('<') {
                return self.read_characters().map(Token::Text);
            }
            if self.enclosed("<!--", "-->")?.is_some() || self.enclosed("<?", "?>")?.is_some() {
                continue;
            }
            if let Some(cdata) = self.enclosed("<![CDATA[", "]]>")? {
                return Ok(Token::Text(Cow::Borrowed(cdata)));
            }
            let Some(closed) = self.enclosed("</", ">")? else {
                return self.read_tag().map(Token::Start);
            };
            if self.open.pop() != Some(closed.trim_end()) {
                return Err(self.error(Fault::Mismatch));
            }
            return Ok(Token::End);
        }
        if self.open.is_empty() { Ok(Token::Eof) } else { Err(self.error(Fault::Unterminated)) }
    }

    fn read_characters(&mut self) -> Result<Cow<'a, str>> {
        let rest = self.rest();
        let raw = &rest[..rest.find('<').unwrap_or(rest.len())];
        self.pos += raw.len();
        self.unescape(raw)
    }

    fn read_tag(&mut self) -> Result<Tag<'a>> {
        self.pos += 1;
        let mut tag = Tag { name: self.read_name()?, attributes: Vec::new() };
        loop {
            let rest = self.rest();
            self.pos += rest.len() - rest.trim_start_matches(is_space).len();
            if self.accept(">") {
                break;
            }
            if self.accept("/>") {
                self.self_closed = true;
                break;
            }
            let name = self.read_name()?;
            if !self.accept("=") {
                return Err(self.error(Fault::Syntax));
            }
            let value = match self.enclosed("\"", "\"")? {
                Some(value) => Some(value),
                None => self.enclosed("'", "'")?,
            };
            let value = value.ok_or_else(|| self.error(Fault::Syntax))?;
            tag.attributes.push((name, self.unescape(value)?));
        }
        self.open.push(tag.name);
        Ok(tag)
    }

    fn read_name(&mut self) -> Result<&'a str> {
        let rest = self.rest();
        let length = rest.bytes().take_while(|&char| is_name_char(char)).count();
        if length == 0 {
            return Err(self.error(Fault::Syntax));
        }
        self.pos += length;
        Ok(&rest[..length])
    }

    fn accept(&mut self, mark: &str) -> bool {
        let is_next = self.rest().starts_with(mark);
        if is_next {
            self.pos += mark.len();
        }
        is_next
    }

    /// If `opening` is next, moves past the `closing` after it and returns what is between them.
    fn enclosed(&mut self, opening: &str, closing: &str) -> Result<Option<&'a str>> {
        if !self.accept(opening) {
            return Ok(None);
        }
        let (inner, _) = self.rest().split_once(closing).ok_or_else(|| self.error(Fault::Unterminated))?;
        self.pos += inner.len() + closing.len();
        Ok(Some(inner))
    }

    fn unescape(&self, raw: &'a str) -> Result<Cow<'a, str>> {
        let Some(mut at) = raw.find('&') else { return Ok(Cow::Borrowed(raw)) };
        let mut text = String::with_capacity(raw.len());
        let mut rest = raw;
        loop {
            text += &rest[..at];
            let (entity, after) = rest[at + 1..].split_once(';').ok_or_else(|| self.error(Fault::Entity))?;
            text.push(character_of(entity).ok_or_else(|| self.error(Fault::Entity))?);
            rest = after;
            match rest.find('&') {
                Some(next) => at = next,
                None => break,
            }
        }
        text += rest;
        Ok(Cow::Owned(text))
    }
}

// --- Writing

#[derive(Clone, Copy)]
pub struct Style {
    /// Write URLs as CDATA.
    pub cdata: bool,
    /// Write characters beyond ASCII as references.
    pub references: bool,
}

fn escape_of(char: char, references: bool) -> Option<Cow<'static, str>> {
    let name = match char {
        '&' => "&amp;",
        '<' => "&lt;",
        '>' => "&gt;",
        '"' => "&quot;",
        '\'' => "&apos;",
        _ if !references || char.is_ascii() => return None,
        _ => {
            let code = u32::from(char);
            return Some(if code < 256 { format!("&#{code};") } else { format!("&#x{code:X};") }.into());
        }
    };
    Some(name.into())
}

type Attributes<'a> = &'a [(&'a str, &'a str)];

pub struct XmlWriter {
    text: String,
    style: Style,
    open: Vec<&'static str>,
}

impl XmlWriter {
    pub fn new(style: Style) -> Self {
        Self { text: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n".into(), style, open: Vec::new() }
    }

    pub fn into_text(self) -> String {
        self.text
    }

    pub fn start(&mut self, name: &'static str, attributes: Attributes) {
        self.write_tag(name, attributes);
        self.text += "\n";
        self.open.push(name);
    }

    pub fn end(&mut self) {
        let name = self.open.pop().expect("an element is open");
        self.indent();
        self.write_end(name);
    }

    pub fn element(&mut self, name: &str, text: &str, attributes: Attributes) {
        self.write_tag(name, attributes);
        self.escape(text);
        self.write_end(name);
    }

    pub fn url(&mut self, name: &str, url: &str, attributes: Attributes) {
        if !self.style.cdata {
            self.element(name, url, attributes);
            return;
        }
        self.write_tag(name, attributes);
        self.text += "<![CDATA[";
        self.text += url;
        self.text += "]]>";
        self.write_end(name);
    }

    /// A line of markup as it stands.
    pub fn raw(&mut self, markup: &str) {
        self.indent();
        self.text += markup;
        self.text += "\n";
    }

    fn indent(&mut self) {
        for _ in &self.open {
            self.text += "  ";
        }
    }

    fn write_tag(&mut self, name: &str, attributes: Attributes) {
        self.indent();
        self.text += "<";
        self.text += name;
        for (attribute, value) in attributes {
            self.text += " ";
            self.text += attribute;
            self.text += "=\"";
            self.escape(value);
            self.text += "\"";
        }
        self.text += ">";
    }

    fn write_end(&mut self, name: &str) {
        self.text += "</";
        self.text += name;
        self.text += ">\n";
    }

    /// Copies the runs between the characters it replaces.
    fn escape(&mut self, text: &str) {
        let mut from = 0;
        for (i, char) in text.char_indices() {
            let Some(replacement) = escape_of(char, self.style.references) else { continue };
            self.text += &text[from..i];
            self.text += &replacement;
            from = i + char.len_utf8();
        }
        self.text += &text[from..];
    }
}
