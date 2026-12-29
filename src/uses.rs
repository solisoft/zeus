//! What the names of a program stand for. The checker writes it down when an
//! editor wants to know.

use std::collections::HashMap;

use crate::builtins::Doc;
use crate::diag::Span;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Variable,
    Parameter,
    Constant,
    Function,
    Method,
    Struct,
    Enum,
    Field,
    Variant,
    /// The name that a type has in a generic function.
    Type,
    /// It comes with the language.
    Known(&'static Doc),
    /// A type that comes with the language.
    KnownType(&'static Doc),
    Keyword,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Use {
    pub at: Span,
    pub kind: Kind,
    /// Where the name is declared, which tells two of them apart.
    pub to: Span,
}

/// A name that can be written at some place.
#[derive(Debug, Clone)]
pub struct Item {
    pub name: String,
    pub kind: Kind,
    /// What it is, in a few words of code.
    pub shows: String,
    pub to: Span,
}

#[derive(Debug, Default)]
pub struct Uses {
    /// In the order of the text, and once for each place.
    pub all: Vec<Use>,
    /// The type of each variable, by the start of its declaration.
    pub types: HashMap<usize, String>,
    /// What could be written in place of `CURSOR`.
    pub items: Option<Vec<Item>>,
}

/// The name that stands where the cursor is while an editor asks what could be
/// there. No program has it.
pub const CURSOR: &str = "__cursor__";

impl Uses {
    /// The name at an offset. The end of a name counts, as a cursor stands there
    /// once the name is typed.
    pub fn at(&self, offset: usize) -> Option<&Use> {
        let after = self.all.partition_point(|u| u.at.start <= offset);
        self.all[..after].last().filter(|u| offset <= u.at.end)
    }

    pub fn of(&self, to: Span) -> impl Iterator<Item = &Use> {
        self.all.iter().filter(move |u| u.to == to)
    }

    pub fn tidy(&mut self) {
        // What was checked last knows more.
        self.all.reverse();
        self.all.sort_by_key(|u| u.at.start);
        self.all.dedup_by_key(|u| u.at.start);
    }
}
