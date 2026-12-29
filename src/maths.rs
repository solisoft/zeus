//! `exp`, `log` and `tanh` on `Float32` and `Float32x8`, written with sums and
//! products only. LLVM can then compute several at once in a loop, and the
//! digits are the same on every machine.

/// The functions that are here.
pub const HERE: [&str; 3] = ["exp", "log", "tanh"];

/// `T` is the float or the vector, `I` the integers of the same size, and `B`
/// one `i1` for each. `~2.5` is the float in every lane, and `^23` the integer.
///
/// `e^x` is `2^n * e^r` with `r` close to 0, for which a polynomial does. Adding
/// a large number and taking it away rounds to `n`, and leaves `n` in its bits.
/// `@part` gives `e^r - 1`, which keeps the digits of a small `x`.
const TEXT: &str = "
define internal T @part.S(T %x, ptr %times) alwaysinline nounwind {
  %a = fmul T %x, ~1.44269504088896341
  %b = fadd T %a, ~12582912.0
  %n = fsub T %b, ~12582912.0
  %c = fmul T %n, ~0.693145751953125
  %d = fmul T %n, ~1.428606765330187e-06
  %e = fsub T %x, %c
  %r = fsub T %e, %d
  %z = fmul T %r, %r
  %p1 = fmul T %r, ~0.0013814768753945827
  %p2 = fadd T %p1, ~0.008368737995624542
  %p3 = fmul T %p2, %r
  %p4 = fadd T %p3, ~0.04166838526725769
  %p5 = fmul T %p4, %r
  %p6 = fadd T %p5, ~0.1666652113199234
  %p7 = fmul T %p6, %r
  %p8 = fadd T %p7, ~0.4999999403953552
  %p9 = fmul T %p8, %z
  %y = fadd T %p9, %r
  %bits = bitcast T %b to I
  %k = sub I %bits, ^1262485504
  store I %k, ptr %times
  ret T %y
}
define internal T @power.S(I %k) alwaysinline nounwind {
  %a = add I %k, ^127
  %b = shl I %a, ^23
  %f = bitcast I %b to T
  ret T %f
}
define internal T @math.exp.S(T %x) alwaysinline nounwind {
  %times = alloca I
  %high = fcmp ogt T %x, ~89.0
  %a = select B %high, T ~89.0, T %x
  %low = fcmp olt T %a, ~-104.0
  %b = select B %low, T ~-104.0, T %a
  %e = call T @part.S(T %b, ptr %times)
  %y = fadd T %e, ~1.0
  %k = load I, ptr %times
  %half = ashr I %k, ^1
  %rest = sub I %k, %half
  %p = call T @power.S(I %half)
  %q = call T @power.S(I %rest)
  %z = fmul T %y, %p
  %out = fmul T %z, %q
  ret T %out
}
define internal T @math.tanh.S(T %x) alwaysinline nounwind {
  %times = alloca I
  %bits = bitcast T %x to I
  %sign = and I %bits, ^-2147483648
  %size.i = and I %bits, ^2147483647
  %size = bitcast I %size.i to T
  %high = fcmp ogt T %size, ~10.0
  %a = select B %high, T ~10.0, T %size
  %two = fadd T %a, %a
  %e = call T @part.S(T %two, ptr %times)
  %k = load I, ptr %times
  %p = call T @power.S(I %k)
  %b = fmul T %e, %p
  %c = fsub T %p, ~1.0
  %up = fadd T %b, %c
  %down = fadd T %up, ~2.0
  %y = fdiv T %up, %down
  %y.i = bitcast T %y to I
  %out.i = or I %y.i, %sign
  %out = bitcast I %out.i to T
  ret T %out
}
; `x` is `2^n * m`, with `m` between 0.7 and 1.4.
define internal T @math.log.S(T %x) alwaysinline nounwind {
  %tiny = fcmp olt T %x, ~1.1754943508222875e-38
  %more = fmul T %x, ~8388608.0
  %v = select B %tiny, T %more, T %x
  %less = select B %tiny, I ^-23, I ^0
  %bits = bitcast T %v to I
  %a = sub I %bits, ^1060439283
  %b = ashr I %a, ^23
  %k = add I %b, %less
  %c = and I %a, ^8388607
  %d = add I %c, ^1060439283
  %m = bitcast I %d to T
  %n = sitofp I %k to T
  %f = fsub T %m, ~1.0
  %g = fadd T %f, ~2.0
  %s = fdiv T %f, %g
  %z = fmul T %s, %s
  %p1 = fmul T %z, ~0.29872819781303406
  %p2 = fadd T %p1, ~0.39977505803108215
  %p3 = fmul T %p2, %z
  %p4 = fadd T %p3, ~0.6666677594184875
  %p = fmul T %p4, %z
  %ff = fmul T %f, %f
  %h = fmul T %ff, ~0.5
  %q1 = fadd T %h, %p
  %q2 = fmul T %s, %q1
  %l = fmul T %n, ~1.428606765330187e-06
  %q3 = fadd T %q2, %l
  %q4 = fsub T %q3, %h
  %q5 = fadd T %q4, %f
  %u = fmul T %n, ~0.693145751953125
  %y = fadd T %q5, %u
  %usual = fcmp olt T %v, ~inf
  %y1 = select B %usual, T %y, T %v
  %none = fcmp oeq T %x, ~0.0
  %y2 = select B %none, T ~-inf, T %y1
  %under = fcmp olt T %x, ~0.0
  %out = select B %under, T ~nan, T %y2
  ret T %out
}
";

/// These functions in LLVM IR, for one float or for a vector.
pub fn text(lanes: usize) -> String {
    let all = |of: &str, value: &str| match lanes {
        1 => value.to_string(),
        n => format!("<{}>", vec![format!("{of} {value}"); n].join(", ")),
    };
    let of = |t: &str| if lanes == 1 { t.to_string() } else { format!("<{lanes} x {t}>") };
    let (float, int, bit) = (of("float"), of("i32"), of("i1"));
    let end = suffix(lanes);
    let word = |w: &str| {
        let (value, after) = w.split_at(w.trim_end_matches(',').len());
        let value = match value.split_at(value.len().min(1)) {
            ("~", x) => all("float", &format!("{:#018X}", (x.parse::<f32>().unwrap_or(f32::NAN) as f64).to_bits())),
            ("^", n) => all("i32", n),
            _ if value == "T" => float.clone(),
            _ if value == "I" => int.clone(),
            _ if value == "B" => bit.clone(),
            _ => value.replace(".S(T", &format!(".{end}({float}")).replace(".S(I", &format!(".{end}({int}")),
        };
        value + after
    };
    let line =
        |l: &str| if l.starts_with(';') { l.to_string() } else { l.split(' ').map(word).collect::<Vec<_>>().join(" ") };
    TEXT.lines().map(line).collect::<Vec<_>>().join("\n") + "\n"
}

pub fn suffix(lanes: usize) -> String {
    if lanes == 1 { "f32".into() } else { format!("v{lanes}f32") }
}
