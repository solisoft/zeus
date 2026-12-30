//! The code of the graphics card for a program without a browser: Vulkan takes
//! SPIR-V, a binary form, where a browser takes the text that `card.rs` writes.
//!
//! This reads that text, which is a small part of WGSL, and only that: what it
//! does not know is a bug here, and says so. It also knows a few things that WGSL
//! has not, for the cards that multiply matrices: numbers of 16 bits, matrices of
//! 16 by 16, and what the turns of a group share.

use std::collections::HashMap;

/// A type of the text. The one of a variable in memory is what it holds.
#[derive(Debug, Clone, PartialEq)]
enum Kind {
    Void,
    Bool,
    I32,
    U32,
    F32,
    F16,
    /// Only in a matrix.
    I8,
    /// A matrix of 16 by 16, whose parts are in the turns of a group. It is on the
    /// left of a product, on its right, or in its sums.
    Grid(Box<Kind>, u32),
    /// `vec2u`, `vec2f` and `vec3u`.
    Vector(Box<Kind>, u32),
    Array(Box<Kind>, u32),
    Struct(usize),
}

impl Kind {
    fn of_two(k: Kind) -> Kind {
        Kind::Vector(Box::new(k), 2)
    }
    fn grid(name: &str) -> Option<Kind> {
        let (kind, side) = match name {
            "left_f16" => (Kind::F16, 0),
            "right_f16" => (Kind::F16, 1),
            "sums_f16" => (Kind::F16, 2),
            "sums_f32" => (Kind::F32, 2),
            "left_i8" => (Kind::I8, 0),
            "right_i8" => (Kind::I8, 1),
            "sums_i32" => (Kind::I32, 2),
            _ => return None,
        };
        Some(Kind::Grid(Box::new(kind), side))
    }
    /// What its numbers are.
    fn part(&self) -> &Kind {
        if let Kind::Grid(of, _) = self { of } else { self }
    }
}

/// A value, by its number in the binary.
#[derive(Debug, Clone)]
struct Value {
    id: u32,
    kind: Kind,
}

/// Where a variable is.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Class {
    Input = 1,
    Uniform = 2,
    Group = 4,
    Private = 6,
    Function = 7,
    Storage = 12,
}

#[derive(Debug, Clone)]
enum Name {
    /// `let`, or a parameter.
    Value(Value),
    /// A variable. For an array of the program, `kind` is the one of an element,
    /// and the variable a structure with the array in it.
    Place { id: u32, kind: Kind, class: Class },
}

/// A place to read or to write.
struct Place {
    id: u32,
    kind: Kind,
    class: Class,
    /// Numbers of indexes, from what `id` is to what is meant.
    path: Vec<u32>,
}

struct Function {
    id: u32,
    params: Vec<(String, Kind)>,
    back: Kind,
    /// Where its body starts in the text.
    body: usize,
}

#[derive(Debug, Clone, Copy, PartialEq)]
struct Token<'a> {
    text: &'a str,
    /// Nothing is between it and the one before.
    close: bool,
}

/// What the instructions are called, and their numbers.
mod op {
    pub const EXT_INST_IMPORT: u32 = 11;
    pub const EXT_INST: u32 = 12;
    pub const MEMORY_MODEL: u32 = 14;
    pub const ENTRY_POINT: u32 = 15;
    pub const EXECUTION_MODE: u32 = 16;
    pub const CAPABILITY: u32 = 17;
    pub const TYPE_VOID: u32 = 19;
    pub const TYPE_BOOL: u32 = 20;
    pub const TYPE_INT: u32 = 21;
    pub const TYPE_FLOAT: u32 = 22;
    pub const TYPE_VECTOR: u32 = 23;
    pub const TYPE_ARRAY: u32 = 28;
    pub const TYPE_RUNTIME_ARRAY: u32 = 29;
    pub const TYPE_STRUCT: u32 = 30;
    pub const TYPE_POINTER: u32 = 32;
    pub const TYPE_FUNCTION: u32 = 33;
    pub const CONSTANT_TRUE: u32 = 41;
    pub const CONSTANT_FALSE: u32 = 42;
    pub const CONSTANT: u32 = 43;
    pub const CONSTANT_NULL: u32 = 46;
    pub const FUNCTION: u32 = 54;
    pub const FUNCTION_PARAMETER: u32 = 55;
    pub const FUNCTION_END: u32 = 56;
    pub const FUNCTION_CALL: u32 = 57;
    pub const VARIABLE: u32 = 59;
    pub const LOAD: u32 = 61;
    pub const STORE: u32 = 62;
    pub const ACCESS_CHAIN: u32 = 65;
    pub const DECORATE: u32 = 71;
    pub const MEMBER_DECORATE: u32 = 72;
    pub const COMPOSITE_CONSTRUCT: u32 = 80;
    pub const COMPOSITE_EXTRACT: u32 = 81;
    pub const EXTENSION: u32 = 10;
    pub const S_DOT: u32 = 4450;
    pub const U_DOT: u32 = 4451;
    pub const CONVERT_F_TO_S: u32 = 110;
    pub const CONVERT_S_TO_F: u32 = 111;
    pub const CONVERT_U_TO_F: u32 = 112;
    pub const CONVERT_F: u32 = 115;
    pub const QUANTIZE_TO_F16: u32 = 116;
    pub const BITCAST: u32 = 124;
    pub const S_NEGATE: u32 = 126;
    pub const F_NEGATE: u32 = 127;
    pub const I_ADD: u32 = 128;
    pub const F_ADD: u32 = 129;
    pub const I_SUB: u32 = 130;
    pub const F_SUB: u32 = 131;
    pub const I_MUL: u32 = 132;
    pub const F_MUL: u32 = 133;
    pub const U_DIV: u32 = 134;
    pub const S_DIV: u32 = 135;
    pub const F_DIV: u32 = 136;
    pub const U_MOD: u32 = 137;
    pub const F_REM: u32 = 140;
    pub const LOGICAL_EQUAL: u32 = 164;
    pub const LOGICAL_NOT_EQUAL: u32 = 165;
    pub const LOGICAL_OR: u32 = 166;
    pub const LOGICAL_AND: u32 = 167;
    pub const LOGICAL_NOT: u32 = 168;
    pub const SELECT: u32 = 169;
    pub const I_EQUAL: u32 = 170;
    pub const I_NOT_EQUAL: u32 = 171;
    pub const U_GREATER: u32 = 172;
    pub const S_GREATER: u32 = 173;
    pub const U_GREATER_EQUAL: u32 = 174;
    pub const S_GREATER_EQUAL: u32 = 175;
    pub const U_LESS: u32 = 176;
    pub const S_LESS: u32 = 177;
    pub const U_LESS_EQUAL: u32 = 178;
    pub const S_LESS_EQUAL: u32 = 179;
    pub const F_EQUAL: u32 = 180;
    pub const F_NOT_EQUAL: u32 = 183; // true when one is not a number
    pub const F_LESS: u32 = 184;
    pub const F_GREATER: u32 = 186;
    pub const F_LESS_EQUAL: u32 = 188;
    pub const F_GREATER_EQUAL: u32 = 190;
    pub const SHIFT_RIGHT_LOGICAL: u32 = 194;
    pub const SHIFT_RIGHT_ARITHMETIC: u32 = 195;
    pub const SHIFT_LEFT: u32 = 196;
    pub const BIT_OR: u32 = 197;
    pub const BIT_XOR: u32 = 198;
    pub const BIT_AND: u32 = 199;
    pub const BIT_NOT: u32 = 200;
    pub const BITS_SIGNED: u32 = 202;
    pub const BITS_UNSIGNED: u32 = 203;
    pub const BARRIER: u32 = 224;
    pub const TYPE_GRID: u32 = 4456;
    pub const LOAD_GRID: u32 = 4457;
    pub const STORE_GRID: u32 = 4458;
    pub const MULTIPLY_GRIDS: u32 = 4459;
    pub const ATOMIC_LOAD: u32 = 227;
    pub const ATOMIC_STORE: u32 = 228;
    pub const ATOMIC_AND: u32 = 240;
    pub const ATOMIC_OR: u32 = 241;
    pub const PHI: u32 = 245;
    pub const LOOP_MERGE: u32 = 246;
    pub const SELECTION_MERGE: u32 = 247;
    pub const LABEL: u32 = 248;
    pub const BRANCH: u32 = 249;
    pub const BRANCH_CONDITIONAL: u32 = 250;
    pub const RETURN: u32 = 253;
    pub const RETURN_VALUE: u32 = 254;
    pub const UNREACHABLE: u32 = 255;
}

/// The functions of `GLSL.std.450` that take numbers with a point, and give one.
const MATHS: [(&str, u32); 18] = [
    ("floor", 8),
    ("ceil", 9),
    ("sin", 13),
    ("cos", 14),
    ("tan", 15),
    ("asin", 16),
    ("acos", 17),
    ("atan", 18),
    ("sinh", 19),
    ("cosh", 20),
    ("tanh", 21),
    ("atan2", 25),
    ("pow", 26),
    ("exp", 27),
    ("log", 28),
    ("log2", 30),
    ("sqrt", 31),
    ("length", 66),
];
const F_ABS: u32 = 4;
const S_ABS: u32 = 5;
const U_MIN: u32 = 38;
const S_MIN: u32 = 39;
const PACK_HALVES: u32 = 58;
const UNPACK_HALVES: u32 = 62;

/// The operators of two sides, from those that hold the least to the most.
const LEVELS: [&[&str]; 9] =
    [&["||"], &["&&"], &["|"], &["^"], &["&"], &["==", "!="], &["<", "<=", ">", ">="], &["<<", ">>"], &["+", "-"]];

type Done<T> = Result<T, String>;

struct Writer<'a> {
    tokens: Vec<Token<'a>>,
    at: usize,
    /// How many numbers are taken.
    next: u32,
    decorations: Vec<u32>,
    /// The types, the constants and the variables of the module.
    globals: Vec<u32>,
    /// What `globals` has, by all of it but its own number.
    known: HashMap<Vec<u32>, u32>,
    /// The whole numbers of the text.
    numbers: HashMap<u32, u32>,
    structs: Vec<(&'a str, Vec<(&'a str, Kind)>)>,
    names: Vec<HashMap<String, Name>>,
    fns: HashMap<String, Function>,
    /// The functions that something calls, to write.
    called: Vec<String>,
    out: Vec<u32>,
    /// The variables of the function, and its lines.
    locals: Vec<u32>,
    body: Vec<u32>,
    /// The block of the lines, or none after a jump.
    block: Option<u32>,
    /// How many things were done that count even if nothing uses their value.
    acts: usize,
    /// Where `break` and `continue` go.
    loops: Vec<(u32, u32)>,
    maths: u32,
    /// It multiplies four numbers of 8 bits at a time.
    fours: bool,
    /// It has numbers of 16 bits, and of 8 bits in matrices.
    halves: bool,
    bytes: bool,
    grids: bool,
}

/// The binary of a kernel that `card.rs` wrote.
pub fn words(code: &str) -> Done<Vec<u32>> {
    let mut w = Writer {
        tokens: tokens(code),
        at: 0,
        next: 1,
        decorations: Vec::new(),
        globals: Vec::new(),
        known: HashMap::new(),
        numbers: HashMap::new(),
        structs: Vec::new(),
        names: vec![HashMap::new()],
        fns: HashMap::new(),
        called: Vec::new(),
        out: Vec::new(),
        locals: Vec::new(),
        body: Vec::new(),
        block: None,
        acts: 0,
        loops: Vec::new(),
        maths: 0,
        fours: false,
        halves: false,
        bytes: false,
        grids: false,
    };
    w.maths = w.fresh();
    let size = w.module()?;
    let main = w.call_later("main")?;
    let mut n = 0;
    while let Some(name) = w.called.get(n).cloned() {
        w.function(&name)?;
        n += 1;
    }
    let input = w.names[0].get("main.id").map(|n| if let Name::Place { id, .. } = n { *id } else { 0 });

    // The version 1.3, that Vulkan 1.1 takes.
    let mut all = vec![0x0723_0203, 0x0001_0300, 0, w.next, 0];
    let mut needs = vec![1]; // Shader
    let mut names = Vec::new();
    if w.fours {
        needs.extend([6019, 6018]); // DotProduct, DotProductInput4x8BitPacked
        names.push("SPV_KHR_integer_dot_product");
    }
    if w.halves {
        needs.extend([9, 4433]); // Float16, StorageBuffer16BitAccess
        names.push("SPV_KHR_16bit_storage");
    }
    if w.bytes {
        needs.push(39); // Int8
    }
    if w.grids {
        needs.extend([6022, 5345]); // CooperativeMatrixKHR, VulkanMemoryModel
        names.extend(["SPV_KHR_cooperative_matrix", "SPV_KHR_vulkan_memory_model"]);
    }
    needs.into_iter().for_each(|n| write(&mut all, op::CAPABILITY, &[n]));
    names.into_iter().for_each(|name| write(&mut all, op::EXTENSION, &letters(name)));
    let mut maths = vec![w.maths];
    maths.extend(letters("GLSL.std.450"));
    write(&mut all, op::EXT_INST_IMPORT, &maths);
    write(&mut all, op::MEMORY_MODEL, &[0, if w.grids { 3 } else { 1 }]); // Logical, then Vulkan or GLSL450
    let mut entry = vec![5, main]; // GLCompute
    entry.extend(letters("main"));
    entry.extend(input);
    write(&mut all, op::ENTRY_POINT, &entry);
    write(&mut all, op::EXECUTION_MODE, &[main, 17, size.0, size.1, 1]); // LocalSize
    all.append(&mut w.decorations);
    all.append(&mut w.globals);
    all.append(&mut w.out);
    Ok(all)
}

fn write(to: &mut Vec<u32>, code: u32, with: &[u32]) {
    to.push((with.len() as u32 + 1) << 16 | code);
    to.extend(with);
}

/// A name in the binary: its letters by four, and a zero at the end.
fn letters(s: &str) -> Vec<u32> {
    let mut bytes = s.as_bytes().to_vec();
    bytes.resize(s.len() / 4 * 4 + 4, 0);
    bytes.chunks(4).map(|c| u32::from_le_bytes([c[0], c[1], c[2], c[3]])).collect()
}

fn tokens(code: &str) -> Vec<Token<'_>> {
    // `>` is always alone: two of them can end a type.
    const TWO: [&str; 9] = ["->", "<=", "==", "!=", "&&", "||", "<<", "++", "--"];
    let mut out = Vec::new();
    let (mut rest, mut close) = (code, false);
    while let Some(c) = rest.chars().next() {
        let word = |c: char| c.is_ascii_alphanumeric() || c == '_';
        let len = if c.is_whitespace() {
            0
        } else if c.is_ascii_digit() {
            // `1.5e-7f` is one number, and `x-7` is not.
            let mut before = ' ';
            let mut ends = |c: char| {
                let sign = (c == '-' || c == '+') && before == 'e';
                before = c;
                !(word(c) || c == '.' || sign)
            };
            rest.find(&mut ends).unwrap_or(rest.len())
        } else if word(c) {
            rest.find(|c| !word(c)).unwrap_or(rest.len())
        } else {
            1 + TWO.iter().any(|t| rest.starts_with(t)) as usize
        };
        if len == 0 {
            rest = &rest[c.len_utf8()..];
        } else {
            out.push(Token { text: &rest[..len], close });
            rest = &rest[len..];
        }
        close = len != 0;
    }
    out
}

impl<'a> Writer<'a> {
    // ---- the text ----------------------------------------------------------

    fn peek(&self) -> &'a str {
        self.tokens.get(self.at).map_or("", |t| t.text)
    }
    fn take(&mut self) -> &'a str {
        let t = self.peek();
        self.at += 1;
        t
    }
    fn eat(&mut self, what: &str) -> bool {
        let is = self.peek() == what;
        self.at += is as usize;
        is
    }
    fn need(&mut self, what: &str) -> Done<()> {
        if self.eat(what) { Ok(()) } else { self.wrong(&format!("`{what}` is missing")) }
    }
    fn wrong<T>(&self, why: &str) -> Done<T> {
        let near = &self.tokens[self.at.saturating_sub(8).min(self.tokens.len())..];
        let near: Vec<&str> = near.iter().take(12).map(|t| t.text).collect();
        Err(format!("{why}, near `{}`", near.join(" ")))
    }
    /// Goes after the `}` of the `{` that was just read.
    fn skip(&mut self) -> Done<()> {
        let mut depth = 1;
        while depth > 0 {
            match self.take() {
                "{" => depth += 1,
                "}" => depth -= 1,
                "" => return self.wrong("a `}` is missing"),
                _ => {}
            }
        }
        Ok(())
    }

    fn kind(&mut self) -> Done<Kind> {
        Ok(match self.take() {
            "bool" => Kind::Bool,
            "i32" => Kind::I32,
            "u32" => Kind::U32,
            "f32" => Kind::F32,
            "f16" => Kind::F16,
            "vec2u" => Kind::of_two(Kind::U32),
            "vec2f" => Kind::of_two(Kind::F32),
            "vec3u" => Kind::Vector(Box::new(Kind::U32), 3),
            // The operations on it are what makes the difference.
            "atomic" => {
                self.need("<")?;
                let of = self.kind()?;
                self.need(">")?;
                of
            }
            "array" => {
                self.need("<")?;
                let of = self.kind()?;
                let count = if self.eat(",") { self.take().parse().unwrap_or(0) } else { 0 };
                self.need(">")?;
                Kind::Array(Box::new(of), count)
            }
            name => match (self.structs.iter().position(|(n, _)| *n == name), Kind::grid(name)) {
                (Some(i), _) => Kind::Struct(i),
                (None, Some(grid)) => grid,
                (None, None) => return self.wrong(&format!("no type is called `{name}`")),
            },
        })
    }

    /// Everything outside the functions. Gives the size of a group.
    fn module(&mut self) -> Done<(u32, u32)> {
        let mut size = (1, 1);
        loop {
            // `@binding(2)`, `@workgroup_size(8, 8)`
            let mut binding = 0;
            while self.eat("@") {
                let name = self.take();
                let mut numbers = Vec::new();
                while self.eat(if numbers.is_empty() { "(" } else { "," }) {
                    numbers.push(self.take().parse().unwrap_or(0));
                }
                match (name, &numbers[..]) {
                    ("compute" | "group", _) => {}
                    ("binding", [n]) => binding = *n,
                    ("workgroup_size", [n]) => size = (*n, 1),
                    ("workgroup_size", [n, m]) => size = (*n, *m),
                    _ => return self.wrong("this attribute is new"),
                }
                if !numbers.is_empty() {
                    self.need(")")?;
                }
            }
            match self.take() {
                "" => return Ok(size),
                "struct" => {
                    let name = self.take();
                    let mut fields = Vec::new();
                    self.need("{")?;
                    while !self.eat("}") {
                        let field = self.take();
                        self.need(":")?;
                        fields.push((field, self.kind()?));
                        self.eat(",");
                    }
                    self.structs.push((name, fields));
                }
                "var" => {
                    self.need("<")?;
                    let class = match self.take() {
                        "uniform" => Class::Uniform,
                        "storage" => Class::Storage,
                        "private" => Class::Private,
                        "workgroup" => Class::Group,
                        _ => return self.wrong("this kind of variable is new"),
                    };
                    let reads = self.eat(",") && self.take() == "read";
                    self.need(">")?;
                    let name = self.take();
                    self.need(":")?;
                    let kind = self.kind()?;
                    self.need(";")?;
                    let id = self.shared(&kind, class, binding, reads);
                    self.names[0].insert(name.into(), Name::Place { id, kind, class });
                }
                "fn" => self.header()?,
                _ => return self.wrong("this is not known outside a function"),
            }
        }
    }

    /// The first line of a function, whose body waits until something calls it.
    fn header(&mut self) -> Done<()> {
        let name = self.take().to_string();
        let mut params = Vec::new();
        self.need("(")?;
        while !self.eat(")") {
            let input = self.eat("@");
            while input && self.take() != ")" {}
            let param = self.take().to_string();
            self.need(":")?;
            let kind = self.kind()?;
            if input {
                let ty = self.pointer(Class::Input, &kind);
                let id = self.fresh();
                write(&mut self.globals, op::VARIABLE, &[ty, id, Class::Input as u32]);
                write(&mut self.decorations, op::DECORATE, &[id, 11, 28]); // BuiltIn GlobalInvocationId
                self.names[0].insert(format!("{name}.{param}"), Name::Place { id, kind, class: Class::Input });
            } else {
                params.push((param, kind));
            }
            self.eat(",");
        }
        let back = if self.eat("->") { self.kind()? } else { Kind::Void };
        self.need("{")?;
        let (id, body) = (self.fresh(), self.at);
        self.fns.insert(name, Function { id, params, back, body });
        self.skip()
    }

    // ---- the types and the constants ---------------------------------------

    fn fresh(&mut self) -> u32 {
        self.next += 1;
        self.next - 1
    }

    /// A type, or a constant of the type `ty`: always the same number for the same one.
    fn global(&mut self, code: u32, ty: Option<u32>, with: &[u32]) -> u32 {
        let key: Vec<u32> = [code, ty.unwrap_or(0)].iter().chain(with).copied().collect();
        if let Some(&id) = self.known.get(&key) {
            return id;
        }
        let id = self.fresh();
        let all: Vec<u32> = ty.into_iter().chain([id]).chain(with.iter().copied()).collect();
        write(&mut self.globals, code, &all);
        self.known.insert(key, id);
        id
    }

    fn ty(&mut self, kind: &Kind) -> u32 {
        match kind {
            Kind::Void => self.global(op::TYPE_VOID, None, &[]),
            Kind::Bool => self.global(op::TYPE_BOOL, None, &[]),
            Kind::I32 => self.global(op::TYPE_INT, None, &[32, 1]),
            Kind::U32 => self.global(op::TYPE_INT, None, &[32, 0]),
            Kind::F32 => self.global(op::TYPE_FLOAT, None, &[32]),
            Kind::F16 => {
                self.halves = true;
                self.global(op::TYPE_FLOAT, None, &[16])
            }
            Kind::I8 => {
                self.bytes = true;
                self.global(op::TYPE_INT, None, &[8, 1])
            }
            Kind::Grid(of, side) => {
                self.grids = true;
                let (of, group) = (self.ty(of), self.number(3)); // Subgroup
                let (size, side) = (self.number(16), self.number(*side));
                self.global(op::TYPE_GRID, None, &[of, group, size, size, side])
            }
            Kind::Vector(of, n) => {
                let of = self.ty(of);
                self.global(op::TYPE_VECTOR, None, &[of, *n])
            }
            Kind::Array(of, n) => {
                let (of, n) = (self.ty(of), self.number(*n));
                self.global(op::TYPE_ARRAY, None, &[of, n])
            }
            Kind::Struct(i) => {
                let fields = self.structs[*i].1.clone();
                let fields: Vec<u32> = fields.iter().map(|(_, k)| self.ty(k)).collect();
                self.global(op::TYPE_STRUCT, None, &fields)
            }
        }
    }
    fn pointer(&mut self, class: Class, to: &Kind) -> u32 {
        let to = self.ty(to);
        self.global(op::TYPE_POINTER, None, &[class as u32, to])
    }

    fn constant(&mut self, kind: Kind, bits: u32) -> Value {
        let ty = self.ty(&kind);
        let id = self.global(op::CONSTANT, Some(ty), &[bits]);
        if kind == Kind::I32 {
            self.numbers.insert(id, bits);
        }
        Value { id, kind }
    }
    fn number(&mut self, n: u32) -> u32 {
        self.constant(Kind::U32, n).id
    }
    fn truth(&mut self, is: bool) -> Value {
        let ty = self.ty(&Kind::Bool);
        let id = self.global(if is { op::CONSTANT_TRUE } else { op::CONSTANT_FALSE }, Some(ty), &[]);
        Value { id, kind: Kind::Bool }
    }
    /// What a variable without a value has.
    fn zero(&mut self, kind: Kind) -> Value {
        let ty = self.ty(&kind);
        Value { id: self.global(op::CONSTANT_NULL, Some(ty), &[]), kind }
    }

    /// A variable of the module. What the program gives is in a structure, with
    /// the place of each thing in it.
    fn shared(&mut self, kind: &Kind, class: Class, binding: u32, reads: bool) -> u32 {
        let id;
        if class == Class::Private {
            let (ty, zero) = (self.pointer(class, kind), self.zero(kind.clone()).id);
            id = self.fresh();
            write(&mut self.globals, op::VARIABLE, &[ty, id, class as u32, zero]);
            return id;
        }
        if class == Class::Group {
            let ty = self.pointer(class, kind);
            id = self.fresh();
            write(&mut self.globals, op::VARIABLE, &[ty, id, class as u32]);
            return id;
        }
        let fields = match kind {
            Kind::Struct(i) => {
                let fields = self.structs[*i].1.clone();
                fields.iter().map(|(_, k)| self.ty(k)).collect()
            }
            Kind::Array(of, _) => {
                let key = vec![u32::MAX, self.ty(of)];
                let many = match self.known.get(&key) {
                    Some(&many) => many,
                    None => {
                        let many = self.fresh();
                        write(&mut self.globals, op::TYPE_RUNTIME_ARRAY, &[many, key[1]]);
                        let size = match **of {
                            Kind::Vector(_, n) => 4 * n,
                            Kind::F16 => 2,
                            _ => 4,
                        };
                        write(&mut self.decorations, op::DECORATE, &[many, 6, size]); // ArrayStride
                        self.known.insert(key, many);
                        many
                    }
                };
                vec![many]
            }
            k => vec![self.ty(k)],
        };
        let whole = self.fresh();
        write(&mut self.globals, op::TYPE_STRUCT, &[&[whole][..], &fields].concat());
        write(&mut self.decorations, op::DECORATE, &[whole, 2]); // Block
        for i in 0..fields.len() as u32 {
            write(&mut self.decorations, op::MEMBER_DECORATE, &[whole, i, 35, 4 * i]); // Offset
        }
        let ty = self.global(op::TYPE_POINTER, None, &[class as u32, whole]);
        id = self.fresh();
        write(&mut self.globals, op::VARIABLE, &[ty, id, class as u32]);
        write(&mut self.decorations, op::DECORATE, &[id, 34, 0]); // DescriptorSet
        write(&mut self.decorations, op::DECORATE, &[id, 33, binding]);
        if class == Class::Storage {
            write(&mut self.decorations, op::DECORATE, &[id, 19]); // Restrict: no two are the same memory
        }
        if reads {
            write(&mut self.decorations, op::DECORATE, &[id, 24]); // NonWritable
        }
        id
    }

    // ---- the lines ---------------------------------------------------------

    fn line(&mut self, code: u32, with: &[u32]) {
        if self.block.is_none() {
            // Nothing comes here, and the lines need a block all the same.
            let label = self.fresh();
            self.label(label);
        }
        write(&mut self.body, code, with);
    }
    fn value(&mut self, code: u32, kind: Kind, with: &[u32]) -> Value {
        let (ty, id) = (self.ty(&kind), self.fresh());
        self.line(code, &[&[ty, id][..], with].concat());
        Value { id, kind }
    }
    fn label(&mut self, id: u32) {
        write(&mut self.body, op::LABEL, &[id]);
        self.block = Some(id);
    }
    /// The last line of a block.
    fn end(&mut self, code: u32, with: &[u32]) {
        self.line(code, with);
        self.block = None;
    }
    /// Goes there, unless the lines already went elsewhere.
    fn jump(&mut self, to: u32) {
        if self.block.is_some() {
            self.end(op::BRANCH, &[to]);
        }
    }

    /// The number of a function, which will be written.
    fn call_later(&mut self, name: &str) -> Done<u32> {
        let Some(f) = self.fns.get(name) else { return self.wrong(&format!("no function is called `{name}`")) };
        if !self.called.iter().any(|n| n == name) {
            self.called.push(name.into());
        }
        Ok(f.id)
    }

    fn function(&mut self, name: &str) -> Done<()> {
        let f = &self.fns[name];
        let (id, params, back) = (f.id, f.params.clone(), f.back.clone());
        self.at = f.body;
        let mut scope = HashMap::new();
        // What the card gives, by the name that the function has for it.
        for (key, n) in &self.names[0] {
            if let Some(key) = key.strip_prefix(name).and_then(|k| k.strip_prefix('.')) {
                scope.insert(key.to_string(), n.clone());
            }
        }
        let result = self.ty(&back);
        let types: Vec<u32> = params.iter().map(|(_, k)| self.ty(k)).collect();
        let whole = self.global(op::TYPE_FUNCTION, None, &[&[result][..], &types].concat());
        write(&mut self.out, op::FUNCTION, &[result, id, 0, whole]);
        for ((name, kind), ty) in params.into_iter().zip(types) {
            let id = self.fresh();
            write(&mut self.out, op::FUNCTION_PARAMETER, &[ty, id]);
            scope.insert(name, Name::Value(Value { id, kind }));
        }
        let first = self.fresh();
        write(&mut self.out, op::LABEL, &[first]);
        self.block = Some(first);
        self.names.push(scope);
        self.lines()?;
        self.names.pop();
        if self.block.is_some() {
            // A function with a result has returned before.
            self.end(if back == Kind::Void { op::RETURN } else { op::UNREACHABLE }, &[]);
        }
        self.out.append(&mut self.locals);
        self.out.append(&mut self.body);
        write(&mut self.out, op::FUNCTION_END, &[]);
        Ok(())
    }

    /// Lines until their `}`, with their own names.
    fn lines(&mut self) -> Done<()> {
        self.names.push(HashMap::new());
        while !self.eat("}") {
            self.statement()?;
        }
        self.names.pop();
        Ok(())
    }

    fn name(&mut self, name: &str, is: Name) {
        self.names.last_mut().expect("a scope").insert(name.into(), is);
    }

    fn statement(&mut self) -> Done<()> {
        match self.peek() {
            "" => return self.wrong("a `}` is missing"),
            "let" => {
                self.at += 1;
                let name = self.take();
                self.need("=")?;
                let value = self.expr()?;
                self.name(name, Name::Value(value));
            }
            "var" => {
                self.at += 1;
                let name = self.take();
                let kind = if self.eat(":") { Some(self.kind()?) } else { None };
                let value = match kind {
                    Some(kind) if self.peek() != "=" => self.zero(kind),
                    _ => {
                        self.need("=")?;
                        self.expr()?
                    }
                };
                let ty = self.pointer(Class::Function, &value.kind);
                let id = self.fresh();
                write(&mut self.locals, op::VARIABLE, &[ty, id, Class::Function as u32]);
                self.line(op::STORE, &[id, value.id]);
                self.name(name, Name::Place { id, kind: value.kind, class: Class::Function });
            }
            "{" => {
                self.at += 1;
                return self.lines();
            }
            "if" => return self.choice(),
            "loop" => {
                self.at += 1;
                self.need("{")?;
                return self.repeat();
            }
            "for" => return self.count(),
            "return" => {
                self.at += 1;
                if self.peek() == ";" {
                    self.end(op::RETURN, &[]);
                } else {
                    let value = self.expr()?;
                    self.end(op::RETURN_VALUE, &[value.id]);
                }
            }
            what @ ("break" | "continue") => {
                self.at += 1;
                let Some(&(end, next)) = self.loops.last() else { return self.wrong("no loop is around it") };
                self.end(op::BRANCH, &[if what == "break" { end } else { next }]);
            }
            _ => self.simple()?,
        }
        self.need(";")
    }

    /// What can also be the step of a `for`: an assignment, or a call.
    fn simple(&mut self) -> Done<()> {
        if self.eat("_") {
            self.need("=")?;
            return self.expr().map(|_| ());
        }
        if self.tokens.get(self.at + 1).is_some_and(|t| t.text == "(") {
            return self.expr().map(|_| ());
        }
        let place = self.place()?;
        let (id, kind) = (self.address(&place), place.kind.clone());
        let value = if self.eat("++") {
            let (now, one) = (self.value(op::LOAD, kind.clone(), &[id]), self.constant(kind.clone(), 1));
            self.value(op::I_ADD, kind.clone(), &[now.id, one.id])
        } else {
            self.need("=")?;
            self.expr()?
        };
        if value.kind != kind {
            return self.wrong(&format!("a {:?} for a {kind:?}", value.kind));
        }
        let seen = self.seen(&place, true);
        self.line(op::STORE, &[&[id, value.id][..], &seen].concat());
        Ok(())
    }

    fn choice(&mut self) -> Done<()> {
        self.need("if")?;
        let test = self.expr()?;
        let (then, other, end) = (self.fresh(), self.fresh(), self.fresh());
        self.line(op::SELECTION_MERGE, &[end, 0]);
        self.end(op::BRANCH_CONDITIONAL, &[test.id, then, other]);
        let goes = self.body.len() - 1;
        self.label(then);
        self.need("{")?;
        self.lines()?;
        self.jump(end);
        if self.eat("else") {
            self.label(other);
            self.need("{")?;
            self.lines()?;
            self.jump(end);
        } else {
            self.body[goes] = end;
        }
        self.label(end);
        Ok(())
    }

    /// The start of a loop: its first block, the one before the next turn, and
    /// the one after the loop.
    fn start(&mut self) -> (u32, u32, u32) {
        let (head, next, end) = (self.fresh(), self.fresh(), self.fresh());
        self.end(op::BRANCH, &[head]);
        self.label(head);
        self.line(op::LOOP_MERGE, &[end, next, 0]);
        let first = self.fresh();
        self.end(op::BRANCH, &[first]);
        self.label(first);
        self.loops.push((end, next));
        (head, next, end)
    }

    fn repeat(&mut self) -> Done<()> {
        let (head, next, end) = self.start();
        self.lines()?;
        self.jump(next);
        self.label(next);
        self.end(op::BRANCH, &[head]);
        self.loops.pop();
        self.label(end);
        Ok(())
    }

    fn count(&mut self) -> Done<()> {
        self.need("for")?;
        self.need("(")?;
        self.names.push(HashMap::new());
        self.statement()?;
        let (head, next, end) = self.start();
        let test = self.expr()?;
        self.need(";")?;
        let inside = self.fresh();
        self.end(op::BRANCH_CONDITIONAL, &[test.id, inside, end]);
        // The step comes before the lines in the text, and after them here.
        let step = self.at;
        while !matches!(self.take(), "{" | "") {}
        self.label(inside);
        self.lines()?;
        self.jump(next);
        self.label(next);
        let after = std::mem::replace(&mut self.at, step);
        self.simple()?;
        self.need(")")?;
        self.at = after;
        self.end(op::BRANCH, &[head]);
        self.names.pop();
        self.loops.pop();
        self.label(end);
        Ok(())
    }

    // ---- the values --------------------------------------------------------

    /// A variable, and what is meant in it.
    fn place(&mut self) -> Done<Place> {
        let name = self.take();
        let Some(Name::Place { id, kind, class }) = self.find(name) else {
            return self.wrong(&format!("no variable is called `{name}`"));
        };
        // What the program gives is the first thing of a structure, but for the
        // one that is a structure.
        let inside = class == Class::Storage;
        let path = if inside { vec![self.number(0)] } else { Vec::new() };
        let mut p = Place { id, kind, class, path };
        loop {
            if self.eat("[") {
                let i = self.expr()?;
                self.need("]")?;
                let (Kind::Array(of, _) | Kind::Grid(of, _)) = p.kind else {
                    return self.wrong("this is not an array");
                };
                (p.kind, _) = (*of, p.path.push(i.id));
            } else if self.eat(".") {
                let (n, kind) = self.field(&p.kind)?;
                let n = self.number(n);
                (p.kind, _) = (kind, p.path.push(n));
            } else {
                return Ok(p);
            }
        }
    }

    fn find(&self, name: &str) -> Option<Name> {
        self.names.iter().rev().find_map(|names| names.get(name)).cloned()
    }

    /// The name of a field, or `x` and `y`: its number and its type.
    fn field(&mut self, of: &Kind) -> Done<(u32, Kind)> {
        let name = self.take();
        let found = match of {
            Kind::Struct(i) => {
                let fields = &self.structs[*i].1;
                fields.iter().position(|(n, _)| *n == name).map(|n| (n as u32, fields[n].1.clone()))
            }
            Kind::Vector(of, n) => {
                ["x", "y", "z"].iter().take(*n as usize).position(|x| *x == name).map(|n| (n as u32, (**of).clone()))
            }
            _ => None,
        };
        found.map_or_else(|| self.wrong(&format!("nothing is called `{name}` there")), Ok)
    }

    fn address(&mut self, p: &Place) -> u32 {
        // An index out of an array has to stay behind the test before it.
        self.acts += (p.class == Class::Storage) as usize;
        if p.path.is_empty() {
            return p.id;
        }
        let (ty, id) = (self.pointer(p.class, &p.kind), self.fresh());
        self.line(op::ACCESS_CHAIN, &[&[ty, id, p.id][..], &p.path].concat());
        id
    }

    fn expr(&mut self) -> Done<Value> {
        self.level(0)
    }

    /// The operator that comes, if it is one of these.
    fn operator(&mut self, of: &[&'static str]) -> Option<&'static str> {
        let next = self.tokens.get(self.at + 1).filter(|t| t.close).map_or("", |t| t.text);
        let (sign, len) = match (self.peek(), next) {
            (">", ">") => (">>", 2),
            (">", "=") => (">=", 2),
            (sign, _) => (sign, 1),
        };
        let found = of.iter().find(|o| **o == sign)?;
        self.at += len;
        Some(found)
    }

    fn level(&mut self, n: usize) -> Done<Value> {
        let Some(signs) = LEVELS.get(n) else { return self.products() };
        let mut a = self.level(n + 1)?;
        while let Some(sign) = self.operator(signs) {
            a = if n < 2 { self.logic(sign == "&&", a)? } else { self.with(sign, a, n + 1)? };
        }
        Ok(a)
    }
    fn products(&mut self) -> Done<Value> {
        let mut a = self.unary()?;
        while let Some(sign) = self.operator(&["*", "/", "%"]) {
            let b = self.unary()?;
            a = self.binary(sign, a, b)?;
        }
        Ok(a)
    }
    fn with(&mut self, sign: &str, a: Value, n: usize) -> Done<Value> {
        let b = self.level(n)?;
        self.binary(sign, a, b)
    }

    /// `and` and `or`: the second side only runs when it counts.
    fn logic(&mut self, and: bool, a: Value) -> Done<Value> {
        let (acts, start, more) = (self.acts, self.body.len(), self.fresh());
        let from = self.block.replace(more);
        let b = self.level(if and { 2 } else { 1 })?;
        if a.kind != Kind::Bool || b.kind != Kind::Bool {
            return self.wrong("this needs two conditions");
        }
        let Some(from) = from.filter(|_| self.acts != acts) else {
            // To compute it for nothing costs less than to choose.
            self.block = from;
            return Ok(self.value(if and { op::LOGICAL_AND } else { op::LOGICAL_OR }, Kind::Bool, &[a.id, b.id]));
        };
        let second = self.body.split_off(start);
        let (last, end) = (self.block.unwrap_or(more), self.fresh());
        self.line(op::SELECTION_MERGE, &[end, 0]);
        let (yes, no) = if and { (more, end) } else { (end, more) };
        self.end(op::BRANCH_CONDITIONAL, &[a.id, yes, no]);
        self.label(more);
        self.body.extend(second);
        self.end(op::BRANCH, &[end]);
        self.label(end);
        let known = self.truth(!and).id;
        Ok(self.value(op::PHI, Kind::Bool, &[known, from, b.id, last]))
    }

    fn unary(&mut self) -> Done<Value> {
        let minus = self.eat("-");
        if self.peek().starts_with(|c: char| c.is_ascii_digit()) {
            return self.literal(minus);
        }
        if minus {
            let x = self.unary()?;
            let code = if x.kind == Kind::F32 { op::F_NEGATE } else { op::S_NEGATE };
            return Ok(self.value(code, x.kind, &[x.id]));
        }
        if self.eat("!") {
            let x = self.unary()?;
            return Ok(self.value(op::LOGICAL_NOT, x.kind, &[x.id]));
        }
        if self.eat("~") {
            let x = self.unary()?;
            return Ok(self.value(op::BIT_NOT, x.kind, &[x.id]));
        }
        let mut value = self.primary()?;
        while self.eat(".") {
            let (n, kind) = self.field(&value.kind)?;
            value = self.value(op::COMPOSITE_EXTRACT, kind, &[value.id, n]);
        }
        Ok(value)
    }

    fn literal(&mut self, minus: bool) -> Done<Value> {
        let text = self.take();
        let (hex, whole) = (text.strip_prefix("0x"), text.trim_end_matches('u'));
        let bits = match hex {
            Some(hex) => u32::from_str_radix(hex.trim_end_matches('u'), 16).ok(),
            None => whole.parse().ok(),
        };
        if let Some(bits) = bits {
            let kind = if whole.len() < text.len() { Kind::U32 } else { Kind::I32 };
            return Ok(self.constant(kind, if minus { bits.wrapping_neg() } else { bits }));
        }
        let Ok(x) = text.trim_end_matches('f').parse::<f32>() else { return self.wrong("this is not a number") };
        Ok(self.constant(Kind::F32, if minus { -x } else { x }.to_bits()))
    }

    fn primary(&mut self) -> Done<Value> {
        if self.eat("(") {
            let value = self.expr()?;
            self.need(")")?;
            return Ok(value);
        }
        let name = self.peek();
        if let "true" | "false" = name {
            self.at += 1;
            return Ok(self.truth(name == "true"));
        }
        match self.find(name) {
            Some(Name::Value(v)) => {
                self.at += 1;
                Ok(v)
            }
            Some(Name::Place { .. }) => {
                let place = self.place()?;
                let from = self.address(&place);
                let seen = self.seen(&place, false);
                Ok(self.value(op::LOAD, place.kind, &[&[from][..], &seen].concat()))
            }
            None => self.call(),
        }
    }

    fn list(&mut self) -> Done<Vec<Value>> {
        let mut all = Vec::new();
        self.need("(")?;
        while !self.eat(")") {
            all.push(self.expr()?);
            if self.peek() != ")" {
                self.need(",")?;
            }
        }
        Ok(all)
    }

    /// A function of the text, one that the card has, or a type.
    fn call(&mut self) -> Done<Value> {
        let name = self.peek();
        if let Some(f) = self.fns.get(name) {
            let (back, wants) = (f.back.clone(), f.params.iter().map(|(_, k)| k.clone()).collect::<Vec<_>>());
            self.at += 1;
            let args = self.list()?;
            if !args.iter().map(|a| &a.kind).eq(wants.iter()) {
                return self.wrong(&format!("`{name}` has other parameters"));
            }
            let mut with = vec![self.call_later(name)?];
            with.extend(args.iter().map(|a| a.id));
            self.acts += 1;
            return Ok(self.value(op::FUNCTION_CALL, back, &with));
        }
        if name.starts_with("atomic") {
            return self.atomic();
        }
        if name == "store_sums" {
            return self.store_grid();
        }
        if let Some(kind) = name.strip_prefix("load_").and_then(Kind::grid) {
            return self.load_grid(kind);
        }
        if name == "bitcast" {
            self.at += 1;
            self.need("<")?;
            let to = self.kind()?;
            self.need(">")?;
            let x = self.one()?;
            return Ok(if x.kind == to { x } else { self.value(op::BITCAST, to, &[x.id]) });
        }
        if !matches!(name, "i32" | "u32" | "f32" | "f16" | "bool" | "vec2u" | "vec2f" | "array")
            && Kind::grid(name).is_none()
            && !self.structs.iter().any(|(n, _)| *n == name)
        {
            self.at += 1;
            let args = self.list()?;
            return self.known(name, &args);
        }
        let to = self.kind()?;
        let args = self.list()?;
        let ids: Vec<u32> = args.iter().map(|a| a.id).collect();
        let wants: Vec<Kind> = match &to {
            _ if args.is_empty() => return Ok(self.zero(to)),
            Kind::Struct(i) => self.structs[*i].1.iter().map(|(_, k)| k.clone()).collect(),
            Kind::Array(of, n) | Kind::Vector(of, n) => vec![(**of).clone(); *n as usize],
            _ => {
                let [x] = &args[..] else { return self.wrong("this makes a number of one other") };
                return self.convert(x.clone(), to);
            }
        };
        if !args.iter().map(|a| &a.kind).eq(wants.iter()) {
            return self.wrong("it has other parts");
        }
        Ok(self.value(op::COMPOSITE_CONSTRUCT, to, &ids))
    }

    fn one(&mut self) -> Done<Value> {
        match &self.list()?[..] {
            [x] => Ok(x.clone()),
            _ => self.wrong("this takes one value"),
        }
    }

    fn convert(&mut self, x: Value, to: Kind) -> Done<Value> {
        if let Kind::Grid(of, _) = &to
            && x.kind == **of
        {
            return Ok(self.value(op::COMPOSITE_CONSTRUCT, to, &[x.id]));
        }
        let code = match (x.kind.part(), to.part()) {
            (a, b) if a == b => return Ok(x),
            (Kind::F16, Kind::F32) | (Kind::F32, Kind::F16) => op::CONVERT_F,
            (Kind::I32, Kind::U32) | (Kind::U32, Kind::I32) => op::BITCAST,
            (Kind::I32, Kind::F32) => op::CONVERT_S_TO_F,
            (Kind::U32, Kind::F32) => op::CONVERT_U_TO_F,
            // The text has made sure that it fits.
            (Kind::F32, Kind::I32) => op::CONVERT_F_TO_S,
            _ => return self.wrong(&format!("a {:?} does not become a {to:?}", x.kind)),
        };
        Ok(self.value(code, to, &[x.id]))
    }

    fn atomic(&mut self) -> Done<Value> {
        let name = self.take();
        self.need("(")?;
        self.need("&")?;
        let place = self.place()?;
        let at = self.address(&place);
        // Between all the turns of the loop, and in no order with the rest.
        let (all, free) = (self.number(1), self.number(0));
        let with = if self.eat(",") { Some(self.expr()?.id) } else { None };
        self.need(")")?;
        Ok(match (name, with) {
            ("atomicLoad", None) => self.value(op::ATOMIC_LOAD, place.kind, &[at, all, free]),
            ("atomicAnd", Some(x)) => self.value(op::ATOMIC_AND, place.kind, &[at, all, free, x]),
            ("atomicOr", Some(x)) => self.value(op::ATOMIC_OR, place.kind, &[at, all, free, x]),
            ("atomicStore", Some(x)) => {
                self.line(op::ATOMIC_STORE, &[at, all, free, x]);
                Value { id: 0, kind: Kind::Void }
            }
            _ => return self.wrong(&format!("`{name}` is new")),
        })
    }

    /// `load_left_f16(&a[from], step, 1)`: rows of 16 numbers that follow, `step`
    /// after each other. With a 0 they are columns.
    fn load_grid(&mut self, kind: Kind) -> Done<Value> {
        self.at += 1;
        self.need("(")?;
        self.need("&")?;
        let place = self.place()?;
        let from = self.address(&place);
        self.need(",")?;
        let step = self.expr()?;
        self.need(",")?;
        let down = self.eat("0");
        if !down {
            self.need("1")?;
        }
        self.need(")")?;
        let down = self.number(down as u32);
        let seen = self.seen(&place, false);
        Ok(self.value(op::LOAD_GRID, kind, &[&[from, down, step.id][..], &seen].concat()))
    }

    /// `store_sums(&a[from], step, 1, x)`: writes them the same way.
    fn store_grid(&mut self) -> Done<Value> {
        self.at += 1;
        self.need("(")?;
        self.need("&")?;
        let place = self.place()?;
        let from = self.address(&place);
        self.need(",")?;
        let step = self.expr()?;
        self.need(",")?;
        let down = self.eat("0");
        if !down {
            self.need("1")?;
        }
        self.need(",")?;
        let x = self.expr()?;
        self.need(")")?;
        let down = self.number(down as u32);
        self.line(op::STORE_GRID, &[from, x.id, down, step.id]);
        Ok(Value { id: 0, kind: Kind::Void })
    }

    /// What a line that reads or writes a place says more, when the other turns of
    /// the group have to see it after a barrier.
    fn seen(&mut self, place: &Place, writes: bool) -> Vec<u32> {
        if place.class != Class::Group {
            return Vec::new();
        }
        // NonPrivatePointer, and MakePointerAvailable or MakePointerVisible.
        vec![if writes { 0x28 } else { 0x30 }, self.number(2)]
    }

    /// A function that every card has.
    fn known(&mut self, name: &str, args: &[Value]) -> Done<Value> {
        use Kind::{F32, I32, U32};
        let ids: Vec<u32> = args.iter().map(|a| a.id).collect();
        let kinds: Vec<&Kind> = args.iter().map(|a| &a.kind).collect();
        let (code, back) = match (name, &kinds[..]) {
            ("select", [a, b, Kind::Bool]) if a == b => {
                return Ok(self.value(op::SELECT, (*a).clone(), &[ids[2], ids[1], ids[0]]));
            }
            ("extractBits", [x, U32, U32]) => {
                let code = if **x == I32 { op::BITS_SIGNED } else { op::BITS_UNSIGNED };
                return Ok(self.value(code, (*x).clone(), &ids));
            }
            ("dot4I8Packed" | "dot4U8Packed", [U32, U32]) => {
                self.fours = true;
                let (code, back) = if name == "dot4I8Packed" { (op::S_DOT, I32) } else { (op::U_DOT, U32) };
                // The last one says that a word has four numbers of 8 bits.
                return Ok(self.value(code, back, &[ids[0], ids[1], 0]));
            }
            // The turns of the group wait for each other, and see what all wrote.
            ("barrier", []) => {
                let (group, order) = (self.number(2), self.number(0x108));
                self.line(op::BARRIER, &[group, group, order]);
                return Ok(Value { id: 0, kind: Kind::Void });
            }
            ("add_products", [_, _, sums]) => {
                let signs = if *sums.part() == I32 { 15 } else { 0 };
                return Ok(self.value(op::MULTIPLY_GRIDS, (*sums).clone(), &[&ids[..], &[signs]].concat()));
            }
            ("quantizeToF16", [F32]) => return Ok(self.value(op::QUANTIZE_TO_F16, F32, &ids)),
            ("abs", [F32]) => (F_ABS, F32),
            ("abs", [I32]) => (S_ABS, I32),
            ("min", [I32, I32]) => (S_MIN, I32),
            ("min", [U32, U32]) => (U_MIN, U32),
            ("pack2x16float", [_]) => (PACK_HALVES, U32),
            ("unpack2x16float", [U32]) => (UNPACK_HALVES, Kind::of_two(F32)),
            _ => match MATHS.iter().find(|(n, _)| *n == name) {
                Some((_, code)) => (*code, F32),
                None => return self.wrong(&format!("the function `{name}` is new")),
            },
        };
        let maths = self.maths;
        Ok(self.value(op::EXT_INST, back, &[&[maths, code][..], &ids].concat()))
    }

    /// A number of the text without a `u`, on a side of one that has no sign.
    fn unsigned(&mut self, x: Value, other: &Kind) -> Value {
        match self.numbers.get(&x.id) {
            Some(&bits) if *other == Kind::U32 => self.constant(Kind::U32, bits),
            _ => x,
        }
    }

    fn binary(&mut self, sign: &str, a: Value, b: Value) -> Done<Value> {
        use op::*;
        // `<<` and `>>` take how far as a number without a sign.
        let shifts = matches!(sign, "<<" | ">>");
        let b = self.unsigned(b, if shifts { &Kind::U32 } else { &a.kind });
        let a = if shifts { a } else { self.unsigned(a, &b.kind) };
        if a.kind != b.kind && !(shifts && b.kind == Kind::U32) {
            return self.wrong(&format!("`{sign}` between a {:?} and a {:?}", a.kind, b.kind));
        }
        let by_kind = |f: u32, s: u32, u: u32| match a.kind.part() {
            Kind::F32 => Some(f),
            Kind::I32 => Some(s),
            Kind::U32 => Some(u),
            _ => None,
        };
        let whole = |code: u32| matches!(a.kind, Kind::I32 | Kind::U32).then_some(code);
        let compares = matches!(sign, "==" | "!=" | "<" | "<=" | ">" | ">=");
        let code = match (sign, &a.kind) {
            ("==", Kind::Bool) => Some(LOGICAL_EQUAL),
            ("!=", Kind::Bool) => Some(LOGICAL_NOT_EQUAL),
            // The sign of the rest is not sure on a card when a number is below 0.
            ("%", Kind::I32) => {
                let many = self.value(S_DIV, Kind::I32, &[a.id, b.id]);
                let all = self.value(I_MUL, Kind::I32, &[many.id, b.id]);
                return Ok(self.value(I_SUB, Kind::I32, &[a.id, all.id]));
            }
            ("==", _) => by_kind(F_EQUAL, I_EQUAL, I_EQUAL),
            ("!=", _) => by_kind(F_NOT_EQUAL, I_NOT_EQUAL, I_NOT_EQUAL),
            ("<", _) => by_kind(F_LESS, S_LESS, U_LESS),
            ("<=", _) => by_kind(F_LESS_EQUAL, S_LESS_EQUAL, U_LESS_EQUAL),
            (">", _) => by_kind(F_GREATER, S_GREATER, U_GREATER),
            (">=", _) => by_kind(F_GREATER_EQUAL, S_GREATER_EQUAL, U_GREATER_EQUAL),
            ("+", _) => by_kind(F_ADD, I_ADD, I_ADD),
            ("-", _) => by_kind(F_SUB, I_SUB, I_SUB),
            ("*", _) => by_kind(F_MUL, I_MUL, I_MUL),
            ("/", _) => by_kind(F_DIV, S_DIV, U_DIV),
            ("%", _) => by_kind(F_REM, F_REM, U_MOD),
            ("<<", _) => whole(SHIFT_LEFT),
            (">>", _) => by_kind(0, SHIFT_RIGHT_ARITHMETIC, SHIFT_RIGHT_LOGICAL),
            ("&", _) => whole(BIT_AND),
            ("|", _) => whole(BIT_OR),
            ("^", _) => whole(BIT_XOR),
            _ => None,
        };
        let Some(code) = code.filter(|c| *c != 0) else {
            return self.wrong(&format!("`{sign}` between two {:?}", a.kind));
        };
        let back = if compares { Kind::Bool } else { a.kind };
        Ok(self.value(code, back, &[a.id, b.id]))
    }
}
