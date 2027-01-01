//! The functions of the runtime that take values and give one: most of what
//! texts and arrays can do. The checker finds them by the name of a method, and
//! this table is all the generator needs to call them.

use Kind::*;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Int,
    Float,
    Bool,
    Str,
    Array,
    /// An array whose items can be anything: the function is also told their size.
    Items,
    /// A result only: a text or nil, which has no address.
    Perhaps,
    Nothing,
}

/// What a function does with the files, the input and the environment.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum System {
    Leaves,
    /// It gives another answer each time, wherever it runs.
    Varies,
    Reads,
    Changes,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Native {
    /// `zs_` comes before it in the runtime.
    pub name: &'static str,
    /// A `Str` that a program leaves out is null.
    pub params: &'static [Kind],
    pub ret: Kind,
    /// It makes something, in the arena that it is given.
    pub makes: bool,
    /// The result has parts of the first value.
    pub shares: bool,
    /// It can fail, and is given its place in the program.
    pub fails: bool,
    pub system: System,
}

const fn native(name: &'static str, params: &'static [Kind], ret: Kind) -> Native {
    Native { name, params, ret, makes: false, shares: false, fails: false, system: System::Leaves }
}
impl Native {
    const fn makes(self) -> Native {
        Native { makes: true, ..self }
    }
    const fn shares(self) -> Native {
        Native { shares: true, ..self }
    }
    const fn fails(self) -> Native {
        Native { fails: true, ..self }
    }
    const fn reads(self) -> Native {
        Native { system: System::Reads, ..self }
    }
    const fn changes(self) -> Native {
        Native { system: System::Changes, ..self }
    }
    /// It writes its result where it is told to.
    pub fn gives_text(&self) -> bool {
        matches!(self.ret, Str | Perhaps)
    }

    /// What the generator writes once for each.
    pub fn declaration(&self) -> String {
        let mut params = Vec::new();
        if self.gives_text() {
            params.push("ptr");
        }
        if self.makes {
            params.push("ptr");
        }
        params.extend(self.params.iter().map(|k| k.reg()));
        if self.params.first() == Some(&Items) {
            params.push("i64");
        }
        if self.fails {
            params.push("i64");
        }
        let ret = match self.ret {
            Str | Perhaps | Nothing => "void",
            Bool => "i1",
            Array | Items => "noalias nonnull ptr",
            k => k.reg(),
        };
        let pure = !self.makes && !self.fails && !self.gives_text() && self.system == System::Leaves;
        let reads = if pure { " memory(read)" } else { "" };
        format!("declare {ret} @zs_{}({}) nounwind{reads}\n", self.name, params.join(", "))
    }
}
impl Kind {
    pub fn reg(self) -> &'static str {
        match self {
            Int => "i64",
            Float => "double",
            Bool => "i1 zeroext",
            _ => "ptr",
        }
    }
}

/// A method: the names it has in Soli, and how many arguments it cannot do
/// without. Two lines can share a name if their numbers of arguments differ.
pub struct Method(pub &'static [&'static str], pub usize, pub Native);

pub static TEXT: &[Method] = &[
    Method(&["split"], 0, native("str_split", &[Str, Str], Array).makes().shares()),
    Method(&["lines"], 0, native("str_lines", &[Str], Array).makes().shares()),
    Method(&["chars"], 0, native("str_list", &[Str], Array).makes().shares()),
    Method(&["substring"], 2, native("str_between", &[Str, Int, Int], Str).shares()),
    Method(&["substring"], 1, native("str_from", &[Str, Int], Str).shares()),
    Method(&["trim", "strip"], 0, native("str_trim", &[Str], Str).shares()),
    Method(&["lstrip"], 0, native("str_ltrim", &[Str], Str).shares()),
    Method(&["rstrip"], 0, native("str_rtrim", &[Str], Str).shares()),
    Method(&["delete_prefix"], 1, native("str_without_start", &[Str, Str], Str).shares()),
    Method(&["delete_suffix"], 1, native("str_without_end", &[Str, Str], Str).shares()),
    Method(&["index_of"], 1, native("str_index", &[Str, Str], Int)),
    Method(&["count"], 1, native("str_count", &[Str, Str], Int)),
    Method(&["includes?", "include?", "contains?", "contains"], 1, native("str_has", &[Str, Str], Bool)),
    Method(&["starts_with?", "starts_with"], 1, native("str_starts", &[Str, Str], Bool)),
    Method(&["ends_with?", "ends_with"], 1, native("str_ends", &[Str, Str], Bool)),
    Method(&["replace"], 2, native("str_replace", &[Str, Str, Str], Str).makes()),
    Method(&["upcase", "uppercase"], 0, native("str_upcase", &[Str], Str).makes()),
    Method(&["downcase", "lowercase"], 0, native("str_downcase", &[Str], Str).makes()),
    Method(&["capitalize"], 0, native("str_capitalize", &[Str], Str).makes()),
    Method(&["reverse"], 0, native("str_reverse", &[Str], Str).makes()),
    Method(&["lpad"], 1, native("str_lpad", &[Str, Int, Str], Str).makes().fails()),
    Method(&["rpad"], 1, native("str_rpad", &[Str, Int, Str], Str).makes().fails()),
    Method(&["to_i"], 0, native("str_to_i", &[Str], Int)),
    Method(&["to_i"], 1, native("str_to_i_base", &[Str, Int], Int).fails()),
    Method(&["to_f"], 0, native("str_to_f", &[Str], Float)),
    Method(&["ord"], 0, native("str_ord", &[Str], Int).fails()),
];

pub static FILE: &[Method] = &[
    Method(&["read"], 1, native("file_read", &[Str], Str).makes().fails().reads()),
    Method(&["lines"], 1, native("file_read", &[Str], Str).makes().fails().reads()),
    Method(&["read_part"], 3, native("file_read_part", &[Str, Int, Int], Str).makes().fails().reads()),
    Method(&["write"], 2, native("file_write", &[Str, Str], Nothing).fails().changes()),
    Method(&["append"], 2, native("file_append", &[Str, Str], Nothing).fails().changes()),
    Method(&["exists"], 1, native("file_exists", &[Str], Bool).reads()),
    Method(&["is_file"], 1, native("file_is_file", &[Str], Bool).reads()),
    Method(&["is_dir"], 1, native("file_is_dir", &[Str], Bool).reads()),
    Method(&["size"], 1, native("file_size", &[Str], Int).fails().reads()),
    Method(&["glob"], 1, native("file_glob", &[Str], Array).makes().reads()),
    Method(&["delete"], 1, native("file_delete", &[Str], Nothing).fails().changes()),
    Method(&["rename"], 2, native("file_rename", &[Str, Str], Nothing).fails().changes()),
    Method(&["copy"], 2, native("file_copy", &[Str, Str], Nothing).fails().changes()),
];
/// `File.write` and `File.append` with a `Byte[]`.
pub static WRITE_BYTES: Native = native("file_write_bytes", &[Str, Array], Nothing).fails().changes();
pub static APPEND_BYTES: Native = native("file_append_bytes", &[Str, Array], Nothing).fails().changes();
pub static SYSTEM: &[Method] = &[
    Method(&["argv"], 0, native("argv", &[], Array).makes().reads()),
    Method(&["status"], 1, native("status", &[Array], Int).fails().changes()),
    Method(&["warn"], 1, native("warn", &[Str], Nothing).changes()),
];
/// The graphics card. A program without a loop for it has none.
pub static GPU: &[Method] =
    &[Method(&["ready?"], 0, Native { system: System::Varies, ..native("card_ready", &[], Bool) })];
/// What is called as a function.
pub static CALLS: &[Method] = &[
    Method(&["input"], 0, native("input", &[Str], Perhaps).makes().changes()),
    Method(&["getenv"], 1, native("getenv", &[Str], Perhaps).makes().reads()),
    Method(&["hasenv"], 1, native("hasenv", &[Str], Bool).reads()),
    Method(&["mkdir_p"], 1, native("mkdir_p", &[Str], Nothing).fails().changes()),
];

/// A text as a program writes it, between quotes.
pub static QUOTE: Native = native("str_quote", &[Str], Str).makes();
pub static REPEAT: Native = native("str_repeat", &[Str, Int], Str).makes().fails();
pub static READ_INT: Native = native("str_int", &[Str], Int).fails();
pub static READ_FLOAT: Native = native("str_float", &[Str], Float).fails();
pub static CHR: Native = native("int_chr", &[Int], Str).makes().fails();
pub static GCD: Native = native("gcd", &[Int, Int], Int).fails();
pub static LCM: Native = native("lcm", &[Int, Int], Int).fails();
pub static CBRT: Native = native("cbrt", &[Float], Float);
pub static RANDOM: Native = Native { system: System::Varies, ..native("random", &[], Float) };
pub static TO_BASE: Native = native("int_base", &[Int, Int], Str).makes().fails();
/// The last one says that the number is a `Float32`.
pub static ROUND_TO: Native = native("round_to", &[Float, Int, Bool], Float);
/// The last one says what the items are.
/// Two arrays of numbers that are the same when their bytes are.
pub static SAME: Native = native("array_same", &[Array, Array, Int], Bool);
pub static JOIN: Native = native("array_text", &[Array, Str, Int], Str).makes();
pub static TAKE: Native = native("array_take", &[Items, Int], Items).makes().shares().fails();
pub static DROP: Native = native("array_drop", &[Items, Int], Items).makes().shares().fails();
pub static SLICE: Native = native("array_slice", &[Items, Int, Int], Items).makes().shares();
pub static REVERSE: Native = native("array_reverse", &[Items], Items).makes().shares();
pub static ADD: Native = native("array_add", &[Items, Items], Items).makes().shares();

pub fn all() -> impl Iterator<Item = &'static Native> {
    let others = [
        &REPEAT,
        &READ_INT,
        &READ_FLOAT,
        &CHR,
        &CBRT,
        &GCD,
        &LCM,
        &RANDOM,
        &TO_BASE,
        &ROUND_TO,
        &JOIN,
        &SAME,
        &TAKE,
        &DROP,
        &SLICE,
        &REVERSE,
        &ADD,
        &WRITE_BYTES,
        &APPEND_BYTES,
        &QUOTE,
    ];
    let methods = [TEXT, FILE, SYSTEM, GPU, CALLS].into_iter().flatten().map(|m| &m.2);
    // `File.lines` is `File.read`, then `lines`.
    methods.filter(|n| !std::ptr::eq(*n, &FILE[1].2)).chain(others)
}
