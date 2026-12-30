//! What a loop of the graphics card computes again at each turn, and does not
//! have to: the drivers leave it there. `xs[(t * heads + h) * part + i]` is one
//! number for all the turns of a loop on `i`, and `i`.
//!
//! An index is a sum of products. Each one is computed before the largest loop
//! that does not change it, and so is what multiplies a counter.

use std::collections::{BTreeMap, HashSet};

/// The loops around a line, from the outside.
#[derive(Default)]
pub struct Around {
    loops: Vec<Loop>,
    names: usize,
}

struct Loop {
    /// The variables that a turn sets.
    sets: HashSet<usize>,
    /// What is computed before it: the names and the values.
    before: Vec<(String, String)>,
}

/// Products that are added up: how many times each one, by what it multiplies.
/// These are names, with the number of loops around that change them.
#[derive(Clone, Default)]
pub struct Sum(BTreeMap<Vec<(usize, String)>, i32>);

impl Sum {
    pub fn number(n: i32) -> Sum {
        Sum([(Vec::new(), n)].into())
    }
    /// All of it goes around past 32 bits, as the numbers of a card do: only the
    /// answer has to fit.
    pub fn plus(mut self, o: Sum, times: i32) -> Sum {
        for (by, n) in o.0 {
            let all = self.0.entry(by).or_default();
            *all = all.wrapping_add(n.wrapping_mul(times));
        }
        self
    }
    /// `None` when that is longer than what it comes from.
    pub fn times(&self, o: &Sum) -> Option<Sum> {
        let mut out = Sum::default();
        for (a, n) in &self.0 {
            for (b, m) in &o.0 {
                let mut by = [&a[..], &b[..]].concat();
                by.sort();
                out = out.plus(Sum([(by, n.wrapping_mul(*m))].into()), 1);
            }
        }
        (out.0.len() <= 8).then_some(out)
    }
}

impl Around {
    pub fn enter(&mut self, sets: HashSet<usize>) {
        self.loops.push(Loop { sets, before: Vec::new() });
    }
    /// What to compute before the loop that ends.
    pub fn leave(&mut self) -> Vec<(String, String)> {
        self.loops.pop().map(|l| l.before).unwrap_or_default()
    }
    pub fn is_empty(&self) -> bool {
        self.loops.is_empty()
    }
    /// A name in a sum. `var` is the variable, or `None` when no loop sets it.
    pub fn name(&self, var: Option<usize>, name: String) -> Sum {
        let changes = |v| self.loops.iter().rposition(|l| l.sets.contains(&v)).map_or(0, |i| i + 1);
        Sum([(vec![(var.map_or(0, changes), name)], 1)].into())
    }

    /// How to write it inside all the loops.
    pub fn write(&mut self, sum: Sum) -> String {
        let mut sum = sum;
        // A number stays at the end: an instruction that reads can add it.
        let number = sum.0.remove(&Vec::new()).unwrap_or(0);
        let text = self.inside(sum, self.loops.len());
        match (text.as_str(), number) {
            ("0", n) => format!("{n}"),
            (_, 0) => text,
            (_, n) => format!("({text} + {n})"),
        }
    }

    /// The same inside `depth` loops.
    fn inside(&mut self, sum: Sum, depth: usize) -> String {
        let mut parts: BTreeMap<Vec<(usize, String)>, Sum> = BTreeMap::new();
        for (by, n) in sum.0.into_iter().filter(|(_, n)| *n != 0) {
            let (here, rest): (Vec<_>, Vec<_>) = by.into_iter().partition(|(level, _)| *level == depth);
            let all = parts.entry(here).or_default();
            *all = std::mem::take(all).plus(Sum([(rest, n)].into()), 1);
        }
        let mut out = Vec::new();
        for (by, times) in parts {
            let mut all: Vec<String> = by.into_iter().map(|(_, name)| name).collect();
            // With no loop left, what remains is a number.
            let times = match times.0.get(&Vec::new()) {
                Some(n) if times.0.len() == 1 => n.to_string(),
                _ => self.before(times, depth),
            };
            if times != "1" || all.is_empty() {
                all.push(times);
            }
            out.push(if all.len() == 1 { all.remove(0) } else { format!("({})", all.join(" * ")) });
        }
        match out.len() {
            0 => "0".into(),
            1 => out.remove(0),
            _ => format!("({})", out.join(" + ")),
        }
    }

    /// The name of a value that is computed before the last of these loops.
    fn before(&mut self, sum: Sum, depth: usize) -> String {
        let text = self.inside(sum, depth - 1);
        if !text.starts_with('(') {
            return text;
        }
        let known = self.loops[depth - 1].before.iter().find(|(_, value)| *value == text);
        if let Some((name, _)) = known {
            return name.clone();
        }
        self.names += 1;
        let name = format!("h{}", self.names);
        self.loops[depth - 1].before.push((name.clone(), text));
        name
    }
}
