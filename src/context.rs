//! `zeus context`: what someone needs to change one function, and no more.

use crate::ast::{FnKind, maker};
use crate::build::effects_json;
use crate::ir::*;
use crate::json::json_str;
use crate::source::Sources;

/// What a function does besides giving a value.
pub fn words(e: Effects) -> Vec<&'static str> {
    let all = [
        (e.prints, "prints"),
        (e.allocates, "allocates"),
        (e.calls_c, "calls C"),
        (e.reads_system, "reads the system"),
        (e.changes_system, "changes the system"),
        (e.runs_block, "runs its block"),
        (e.keeps, "uses what the library keeps"),
    ];
    all.into_iter().filter(|(b, _)| *b).map(|(_, n)| n).collect()
}

/// The structs a type is made of, in the order they are met.
fn collect(m: &Module, t: &Ty, out: &mut Vec<usize>) {
    match t {
        Ty::Array(t) | Ty::Opt(t) => collect(m, t, out),
        Ty::Hash(k, v) => {
            collect(m, k, out);
            collect(m, v, out);
        }
        Ty::Struct(i) => {
            // `Stack<Int>` is written as `Stack<T>`.
            let (i, types) = m.structs[*i].of.as_ref().map_or((*i, &[][..]), |(i, types)| (*i, types));
            types.iter().for_each(|t| collect(m, t, out));
            if out.contains(&i) {
                return;
            }
            // What a method returns with the fields it changes is not written.
            if !m.structs[i].name.contains('.') {
                out.push(i);
            }
            for (_, t) in &m.structs[i].fields {
                collect(m, t, out);
            }
        }
        _ => {}
    }
}

pub fn context(m: &Module, src: &Sources, name: &str, json: bool) -> Option<String> {
    let last = m.fns.len() - 1;
    // Two files can have a private function of this name: the first file wins.
    let place = |i: &usize| src.file(m.fns[*i].span.start);
    let is = |f: &Func| f.name == name || f.kind == FnKind::Keep && f.name == maker(name);
    let i = (0..last).filter(|&i| is(&m.fns[i])).min_by_key(place)?;
    let (f, file) = (&m.fns[i], &src.files[place(&i)].path);
    let text = |s: crate::diag::Span| src.slice(s);
    // A version of a generic function stands for the function itself.
    let whole = |i: usize| m.fns[i].made_from.unwrap_or(i);
    let once = |mut v: Vec<usize>| {
        let mut seen = Vec::new();
        v.retain(|i| !seen.contains(i) && (seen.push(*i), true).1);
        v
    };
    let mut e = f.effects;
    let mut changes = f.method.as_ref().map_or(Vec::new(), |m| m.changes.clone());
    for v in m.fns.iter().filter(|v| v.made_from == Some(i)) {
        e.prints |= v.effects.prints;
        e.allocates |= v.effects.allocates;
        e.calls_c |= v.effects.calls_c;
        e.reads_system |= v.effects.reads_system;
        e.changes_system |= v.effects.changes_system;
        e.keeps |= v.effects.keeps;
        let more = v.method.iter().flat_map(|m| &m.changes).filter(|c| !changes.contains(c)).cloned();
        changes.extend(more.collect::<Vec<_>>());
    }
    let signature = |f: &Func| {
        let base =
            if f.generic { text(f.head).split_whitespace().collect::<Vec<_>>().join(" ") } else { m.signature(f) };
        if f.pure && !base.starts_with("pure ") { format!("pure {base}") } else { base }
    };
    let mut structs = Vec::new();
    let callees = once(f.calls.iter().map(|&c| whole(c)).collect()).into_iter().map(|c| &m.fns[c]);
    // `==` on arrays is a call to the compiler, and nobody wrote one.
    let callees = callees.filter(|g| !g.name.starts_with('('));
    for g in std::iter::once(f).chain(callees.clone()) {
        let ret = g.method.as_ref().map_or(&g.ret, |m| &m.ret);
        g.params.iter().map(|(_, t)| t).chain([ret]).for_each(|t| collect(m, t, &mut structs));
    }
    f.vars.iter().for_each(|v| collect(m, &v.ty, &mut structs));
    // The methods of a struct without their bodies.
    let outline = |s: crate::diag::Span| {
        let mut out = String::new();
        let mut at = s.start;
        for g in m.fns.iter().filter(|g| g.method.is_some() && g.made_from.is_none()) {
            if s.start < g.span.start && g.span.end <= s.end {
                out.push_str(&src.text[at..g.head.end]);
                at = g.span.end;
            }
        }
        out + &src.text[at..s.end]
    };
    // A method starts where its struct puts it.
    let body = {
        let margin = src.at(f.span.start).2 - 1;
        let cut = |l: &str| l.get(..margin).filter(|m| m.trim().is_empty()).map_or(l, |_| &l[margin..]).to_string();
        text(f.span).split('\n').map(cut).collect::<Vec<_>>().join("\n")
    };
    let changes: Vec<String> = changes.iter().map(|c| format!("@{c}")).collect();
    let calls: Vec<String> = callees.map(signature).collect();
    let callers = (0..=last).filter(|&g| m.fns[g].calls.iter().any(|&c| whole(c) == i)).map(whole).collect();
    let callers: Vec<String> = once(callers).into_iter().map(|g| m.fns[g].name.clone()).collect();
    let structs: Vec<String> = structs.iter().map(|&s| outline(m.structs[s].span)).collect();
    if json {
        let list = |v: &[String]| v.iter().map(|s| json_str(s)).collect::<Vec<_>>().join(",");
        return Some(format!(
            "{{\"function\":{},\"file\":{},\"signature\":{},\"effects\":{},\"changes\":[{}],\"source\":{},\"calls\":[{}],\"called_by\":[{}],\"structs\":[{}]}}",
            json_str(name),
            json_str(file),
            json_str(&signature(f)),
            effects_json(e),
            list(&changes),
            json_str(&body),
            list(&calls),
            list(&callers),
            list(&structs)
        ));
    }
    let effects = words(e);
    let or_none = |v: Vec<String>, sep: &str| if v.is_empty() { "nothing".to_string() } else { v.join(sep) };
    let mut o = String::new();
    if place(&i) > 0 {
        o.push_str(&format!("# in {file}\n"));
    }
    o.push_str(&format!("# effects: {}\n", if effects.is_empty() { "none".into() } else { effects.join(", ") }));
    if !changes.is_empty() {
        o.push_str(&format!("# changes: {}\n", changes.join(", ")));
    }
    o.push_str(&format!("# called by: {}\n", or_none(callers, ", ")));
    o.push_str(&format!("# calls: {}\n\n", or_none(calls, "\n#        ")));
    for s in structs {
        o.push_str(&format!("{s}\n\n"));
    }
    o.push_str(&format!("{body}\n"));
    Some(o)
}
