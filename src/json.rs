//! JSON, as the messages of an editor need it.

use std::fmt;

#[derive(Debug, Clone, PartialEq)]
pub enum Json {
    Null,
    Bool(bool),
    Number(f64),
    Text(String),
    List(Vec<Json>),
    Map(Vec<(String, Json)>),
}

/// Deeper than any message, and than the stack is.
const DEEPEST: usize = 200;

impl Json {
    pub fn parse(text: &str) -> Option<Json> {
        let mut r = Reader { b: text.as_bytes(), i: 0 };
        let v = r.value(0)?;
        r.spaces();
        (r.i == r.b.len()).then_some(v)
    }

    /// The value at the end of a path such as `textDocument.uri`.
    pub fn get(&self, path: &str) -> &Json {
        path.split('.').fold(self, |v, key| match v {
            Json::Map(all) => all.iter().find(|(k, _)| k == key).map_or(&Json::Null, |(_, v)| v),
            _ => &Json::Null,
        })
    }
    pub fn text(&self) -> Option<&str> {
        if let Json::Text(s) = self { Some(s) } else { None }
    }
    pub fn number(&self) -> Option<usize> {
        if let Json::Number(n) = self { Some(*n as usize) } else { None }
    }
    pub fn list(&self) -> &[Json] {
        if let Json::List(l) = self { l } else { &[] }
    }
}

impl From<&str> for Json {
    fn from(s: &str) -> Json {
        Json::Text(s.to_string())
    }
}
impl From<String> for Json {
    fn from(s: String) -> Json {
        Json::Text(s)
    }
}
impl From<usize> for Json {
    fn from(n: usize) -> Json {
        Json::Number(n as f64)
    }
}
impl From<bool> for Json {
    fn from(b: bool) -> Json {
        Json::Bool(b)
    }
}
impl From<Vec<Json>> for Json {
    fn from(l: Vec<Json>) -> Json {
        Json::List(l)
    }
}
impl<const N: usize> From<[(&str, Json); N]> for Json {
    fn from(all: [(&str, Json); N]) -> Json {
        Json::Map(all.into_iter().map(|(k, v)| (k.to_string(), v)).collect())
    }
}

impl fmt::Display for Json {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Json::Null => write!(f, "null"),
            Json::Bool(b) => write!(f, "{b}"),
            Json::Number(n) => write!(f, "{n}"),
            Json::Text(s) => write!(f, "{}", json_str(s)),
            Json::List(all) => {
                write!(f, "[")?;
                for (i, v) in all.iter().enumerate() {
                    write!(f, "{}{v}", if i > 0 { "," } else { "" })?;
                }
                write!(f, "]")
            }
            Json::Map(all) => {
                write!(f, "{{")?;
                for (i, (k, v)) in all.iter().enumerate() {
                    write!(f, "{}{}:{v}", if i > 0 { "," } else { "" }, json_str(k))?;
                }
                write!(f, "}}")
            }
        }
    }
}

/// A text as JSON writes it.
pub fn json_str(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

struct Reader<'a> {
    b: &'a [u8],
    i: usize,
}

impl Reader<'_> {
    fn spaces(&mut self) {
        while matches!(self.b.get(self.i), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.i += 1;
        }
    }

    fn eat(&mut self, text: &str) -> bool {
        let hit = self.b[self.i..].starts_with(text.as_bytes());
        self.i += if hit { text.len() } else { 0 };
        hit
    }

    fn value(&mut self, depth: usize) -> Option<Json> {
        self.spaces();
        match *self.b.get(self.i)? {
            _ if depth > DEEPEST => None,
            b'"' => self.string().map(Json::Text),
            b'[' => {
                self.i += 1;
                let mut all = Vec::new();
                loop {
                    self.spaces();
                    if self.eat("]") {
                        return Some(Json::List(all));
                    }
                    if !all.is_empty() && !self.eat(",") {
                        return None;
                    }
                    all.push(self.value(depth + 1)?);
                }
            }
            b'{' => {
                self.i += 1;
                let mut all = Vec::new();
                loop {
                    self.spaces();
                    if self.eat("}") {
                        return Some(Json::Map(all));
                    }
                    if !all.is_empty() && !self.eat(",") {
                        return None;
                    }
                    self.spaces();
                    let key = self.string()?;
                    self.spaces();
                    if !self.eat(":") {
                        return None;
                    }
                    all.push((key, self.value(depth + 1)?));
                }
            }
            b't' => self.eat("true").then_some(Json::Bool(true)),
            b'f' => self.eat("false").then_some(Json::Bool(false)),
            b'n' => self.eat("null").then_some(Json::Null),
            _ => {
                let start = self.i;
                while matches!(self.b.get(self.i), Some(b'-' | b'+' | b'.' | b'e' | b'E' | b'0'..=b'9')) {
                    self.i += 1;
                }
                std::str::from_utf8(&self.b[start..self.i]).ok()?.parse().ok().map(Json::Number)
            }
        }
    }

    fn string(&mut self) -> Option<String> {
        if !self.eat("\"") {
            return None;
        }
        let mut out = Vec::new();
        loop {
            // Most of a text goes in one piece.
            let rest = &self.b[self.i..];
            let n = rest.iter().position(|c| matches!(c, b'"' | b'\\'))?;
            out.extend_from_slice(&rest[..n]);
            self.i += n + 1;
            if rest[n] == b'"' {
                return String::from_utf8(out).ok();
            }
            self.i += 1;
            let c = match *self.b.get(self.i - 1)? {
                b'n' => '\n',
                b't' => '\t',
                b'r' => '\r',
                b'b' => '\u{8}',
                b'f' => '\u{c}',
                b'u' => {
                    let first = self.unit()?;
                    // Two of them make a character above 65535.
                    let pair = (0xd800..0xdc00).contains(&first) && self.eat("\\u");
                    let code = if pair {
                        let second = self.unit()?;
                        0x10000 + ((first - 0xd800) << 10) + (second.wrapping_sub(0xdc00) & 0x3ff)
                    } else {
                        first
                    };
                    char::from_u32(code).unwrap_or('\u{fffd}')
                }
                c => c as char,
            };
            out.extend_from_slice(c.encode_utf8(&mut [0; 4]).as_bytes());
        }
    }

    fn unit(&mut self) -> Option<u32> {
        let digits = std::str::from_utf8(self.b.get(self.i..self.i + 4)?).ok()?;
        self.i += 4;
        u32::from_str_radix(digits, 16).ok()
    }
}
