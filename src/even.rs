//! Loops of a graphics card whose time only depends on the numbers they start
//! with, and not on what is in the arrays. The program may then send the next one
//! without waiting: it knows how long the card has work.

use std::collections::{HashMap, HashSet};

use crate::ir::*;

/// Do these lines take the same time for any content of the arrays? `m` has the
/// functions they call.
pub fn is_even(m: &Module, lines: &[TStmt]) -> bool {
    let mut e = Even { m, loose: HashSet::new(), fns: HashMap::new() };
    e.look(lines, &[]);
    e.all(lines)
}

struct Even<'a> {
    m: &'a Module,
    /// The variables that may come from an array, in the lines being read.
    loose: HashSet<usize>,
    /// What was found for each function. One that calls itself is not even.
    fns: HashMap<usize, bool>,
}

impl Even<'_> {
    /// Finds the variables that may come from an array. The arguments of a
    /// function may.
    fn look(&mut self, lines: &[TStmt], args: &[usize]) {
        let (mut sets, mut values) = (HashMap::<usize, usize>::new(), Vec::new());
        self.loose = args.iter().copied().collect();
        walk(lines, &mut |n| match n {
            Node::Sets(v, _) => *sets.entry(v).or_default() += 1,
            Node::Value(v, e) => values.push((v, e)),
            Node::Each(v, _) => drop(self.loose.insert(v)),
            _ => {}
        });
        // The value of a variable that changes depends on the way that led there.
        self.loose.extend(sets.iter().filter(|(_, n)| **n > 1).map(|(v, _)| *v));
        loop {
            let new: Vec<usize> =
                values.iter().filter(|(v, e)| !self.loose.contains(v) && self.varies(e)).map(|(v, _)| *v).collect();
            if new.is_empty() {
                return;
            }
            self.loose.extend(new);
        }
    }

    fn varies(&self, e: &TExpr) -> bool {
        let mut any = false;
        walk_expr(e, &mut |n| {
            if let Node::Expr(e) = n {
                any |= match &e.kind {
                    TKind::Var(v) => self.loose.contains(v),
                    TKind::Index(..) | TKind::Call(..) | TKind::CallBlock(..) => true,
                    _ => false,
                };
            }
        });
        any
    }

    fn all(&mut self, lines: &[TStmt]) -> bool {
        // What comes after a line that may end the turn is not always there.
        let mut ended = false;
        lines.iter().all(|line| {
            let good = self.line(line) && !(ended && has_loop(line));
            ended |= matches!(line, TStmt::If { cond, .. } if has_jump(line) && self.varies(cond));
            good
        })
    }

    fn line(&mut self, line: &TStmt) -> bool {
        match line {
            TStmt::Set { value: e, .. } | TStmt::Expr(e) | TStmt::Return(Some(e)) => self.value(e),
            TStmt::Store { idx, value, .. } => self.value(idx) && self.value(value),
            TStmt::If { cond, then, els } => {
                let sometimes = self.varies(cond) && then.iter().chain(els).any(has_loop);
                !sometimes && self.value(cond) && self.all(then) && self.all(els)
            }
            // A turn that ends the loop does it for some contents.
            TStmt::ForRange { from, to, body, .. } => {
                !self.varies(from) && !self.varies(to) && !body.iter().any(has_jump) && self.all(body)
            }
            TStmt::ForEach { body, .. } => !body.iter().any(has_jump) && self.all(body),
            TStmt::Arena(body) => self.all(body),
            TStmt::Next | TStmt::Break | TStmt::Return(None) => true,
            _ => false,
        }
    }

    /// The loops inside a value, and in the functions that it calls.
    fn value(&mut self, e: &TExpr) -> bool {
        let (mut inside, mut calls) = (Vec::new(), Vec::new());
        walk_expr(e, &mut |n| {
            if let Node::Expr(e) = n {
                match &e.kind {
                    TKind::Do(lines, _) => inside.push(&lines[..]),
                    TKind::Call(f, _) => calls.push(*f),
                    _ => {}
                }
            }
        });
        inside.into_iter().all(|lines| self.all(lines)) && calls.into_iter().all(|f| self.function(f))
    }

    fn function(&mut self, f: usize) -> bool {
        if let Some(known) = self.fns.get(&f) {
            return *known;
        }
        self.fns.insert(f, false);
        let here = std::mem::take(&mut self.loose);
        let f_ = &self.m.fns[f];
        self.look(&f_.body, &(0..f_.params.len()).collect::<Vec<_>>());
        let good = self.all(&f_.body);
        self.loose = here;
        self.fns.insert(f, good);
        good
    }
}

fn has_loop(line: &TStmt) -> bool {
    let mut any = matches!(line, TStmt::ForRange { .. } | TStmt::ForEach { .. } | TStmt::While { .. });
    any |= match line {
        TStmt::If { then, els, .. } => then.iter().chain(els).any(has_loop),
        TStmt::Arena(body) => body.iter().any(has_loop),
        _ => false,
    };
    // A function may have one, and so may a block.
    walk(std::slice::from_ref(line), &mut |n| {
        if let Node::Expr(TExpr { kind: TKind::Call(..) | TKind::Do(..), .. }) = n {
            any = true;
        }
    });
    any
}

/// Can this line leave the loop around it, or the function?
fn has_jump(line: &TStmt) -> bool {
    match line {
        TStmt::Break | TStmt::Next | TStmt::Return(_) => true,
        TStmt::If { then, els, .. } => then.iter().chain(els).any(has_jump),
        TStmt::Arena(body) => body.iter().any(has_jump),
        TStmt::ForRange { body, .. } | TStmt::ForEach { body, .. } => body.iter().any(has_jump),
        _ => false,
    }
}
