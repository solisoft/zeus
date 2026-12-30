//! Functions that keep a value in an array they are given. A function does not
//! know how long that array lives, so it cannot tell whether the value lives as
//! long. Its callers know: they are the ones to check. The call is right when
//! everything given can be freed with what the function makes, that is when all
//! the arrays were made in the arena of the call.

use std::collections::HashMap;

use super::Checker;
use crate::diag::{Diag, Span};
use crate::ir::*;

/// A value that a function puts in an array it did not make.
#[derive(Clone)]
pub struct Keep {
    value: Span,
    /// The name `push`, when `push_copy` would do.
    push: Option<Span>,
}

pub struct Call {
    /// The function that has the call, unless it is the program itself.
    from: Option<usize>,
    to: usize,
    name: String,
    span: Span,
    /// What ends before the arrays.
    ends: &'static str,
    /// The arrays may come from the caller of `from`, which then has to check.
    passes: bool,
}

#[derive(Default)]
pub struct Keeps {
    /// The function being checked.
    pub here: Option<usize>,
    found: HashMap<usize, Keep>,
    calls: Vec<Call>,
}

impl Checker<'_> {
    /// Can the callers answer for this value? It lives as long as what the
    /// function returns, and so does the shortest array it can be given.
    pub fn callers_check(&mut self, arr: &TExpr, v: &TExpr, push: Option<Span>) -> bool {
        // Deeper, what is read from the array later could pass for something
        // that ends with the arena.
        let flat = self.level == 1 || !self.holds_refs(&v.ty);
        // What the host gives has only numbers: this array is one that the
        // library keeps.
        if arr.reg.lo > 0 || v.reg.hi > 1 || !flat || self.kept.host {
            return false;
        }
        if let Some(f) = self.keeps.here {
            // In a function for any type, the same line pushes other values too.
            let push = push.filter(|_| v.ty == Ty::Str && self.current.is_none());
            self.keeps.found.entry(f).or_insert(Keep { value: v.span, push });
        }
        true
    }

    /// Notes a call that would be wrong if the function kept something.
    pub fn may_keep(&mut self, f: usize, name: &str, reg: Region, span: Span) {
        let from = self.keeps.here;
        // Everything the program can reach at this depth ends with it.
        if reg.lo >= self.level || from.is_none() && self.level == 1 {
            return;
        }
        let ends = match self.level {
            l if self.turn == Some(l) => "the turn of its loop",
            1 if self.kept.host => "the call",
            _ => "this `arena`",
        };
        let passes = self.level == 1 && !self.kept.host;
        self.keeps.calls.push(Call { from, to: f, name: name.into(), span, ends, passes });
    }

    /// Finds the functions that keep something through others, and reports the
    /// calls that are wrong.
    pub fn check_keeps(&mut self) {
        let Keeps { mut found, calls, .. } = std::mem::take(&mut self.keeps);
        loop {
            let before = found.len();
            for c in calls.iter().filter(|c| c.passes) {
                if let (Some(k), Some(f)) = (found.get(&c.to).cloned(), c.from) {
                    found.entry(f).or_insert(k);
                }
            }
            if found.len() == before {
                break;
            }
        }
        let first = self.diags.len();
        for c in calls.iter().filter(|c| !c.passes) {
            let Some(k) = found.get(&c.to) else { continue };
            // The versions of a function have the same calls.
            if self.diags[first..].iter().any(|d| d.span == c.span) {
                continue;
            }
            let (file, line, _) = self.src.at(k.value.start);
            let at = format!("{}:{line}", file.path);
            let msg = format!("`{}` keeps a value in an array that lives longer than {}", c.name, c.ends);
            let d = Diag::new("E0302", c.span, msg);
            self.err(match k.push {
                Some(push) => d.help(format!("`push_copy` at {at} copies the string to where the array lives")).fix(
                    push,
                    "push_copy",
                    true,
                ),
                None => d.help(format!("it does it at {at}: make the array in {} too, or call it outside", c.ends)),
            });
        }
    }
}
