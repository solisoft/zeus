//! `zeus context`: what someone needs to change one function, and no more.

use crate::build::effects_json;
use crate::diag::json_str;
use crate::ir::*;
use crate::source::Sources;

/// The structs a type is made of, in the order they are met.
fn collect(m: &Module, t: &Ty, out: &mut Vec<usize>) {
    match t {
        Ty::Array(t) | Ty::Opt(t) => collect(m, t, out),
        Ty::Hash(k, v) => {
            collect(m, k, out);
            collect(m, v, out);
        }
        Ty::Struct(i) if !out.contains(i) => {
            out.push(*i);
            for (_, t) in &m.structs[*i].fields {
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
    let i = (0..last).filter(|&i| m.fns[i].name == name).min_by_key(place)?;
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
    for v in m.fns.iter().filter(|v| v.made_from == Some(i)) {
        e.prints |= v.effects.prints;
        e.allocates |= v.effects.allocates;
        e.calls_c |= v.effects.calls_c;
    }
    let signature = |f: &Func| {
        if f.generic { text(f.head).split_whitespace().collect::<Vec<_>>().join(" ") } else { m.signature(f) }
    };
    let mut structs = Vec::new();
    let callees = once(f.calls.iter().map(|&c| whole(c)).collect()).into_iter().map(|c| &m.fns[c]);
    for g in std::iter::once(f).chain(callees.clone()) {
        g.params.iter().map(|(_, t)| t).chain([&g.ret]).for_each(|t| collect(m, t, &mut structs));
    }
    f.vars.iter().for_each(|v| collect(m, &v.ty, &mut structs));
    let calls: Vec<String> = callees.map(signature).collect();
    let callers = (0..=last).filter(|&g| m.fns[g].calls.iter().any(|&c| whole(c) == i)).map(whole).collect();
    let callers: Vec<String> = once(callers).into_iter().map(|g| m.fns[g].name.clone()).collect();
    let structs: Vec<&str> = structs.iter().map(|&s| text(m.structs[s].span)).collect();
    if json {
        let list = |v: &[String]| v.iter().map(|s| json_str(s)).collect::<Vec<_>>().join(",");
        let structs: Vec<String> = structs.iter().map(|s| s.to_string()).collect();
        return Some(format!(
            "{{\"function\":{},\"file\":{},\"signature\":{},\"effects\":{},\"source\":{},\"calls\":[{}],\"called_by\":[{}],\"structs\":[{}]}}",
            json_str(name),
            json_str(file),
            json_str(&signature(f)),
            effects_json(e),
            json_str(text(f.span)),
            list(&calls),
            list(&callers),
            list(&structs)
        ));
    }
    let effects: Vec<&str> =
        [(e.prints, "prints"), (e.allocates, "allocates"), (e.calls_c, "calls C"), (e.runs_block, "runs its block")]
            .iter()
            .filter(|(b, _)| *b)
            .map(|(_, n)| *n)
            .collect();
    let or_none = |v: Vec<String>, sep: &str| if v.is_empty() { "nothing".to_string() } else { v.join(sep) };
    let mut o = String::new();
    if place(&i) > 0 {
        o.push_str(&format!("# in {file}\n"));
    }
    o.push_str(&format!("# effects: {}\n", if effects.is_empty() { "none".into() } else { effects.join(", ") }));
    o.push_str(&format!("# called by: {}\n", or_none(callers, ", ")));
    o.push_str(&format!("# calls: {}\n\n", or_none(calls, "\n#        ")));
    for s in structs {
        o.push_str(&format!("{s}\n\n"));
    }
    o.push_str(&format!("{}\n", text(f.span)));
    Some(o)
}
