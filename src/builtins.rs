//! What comes with the language, in words: what an editor shows of a method or
//! of a function that no program declares.

use crate::ir::Ty;
use crate::natives;

/// A name with what it takes and gives, and what it does.
#[derive(Debug, PartialEq, Eq)]
pub struct Doc(pub &'static str, pub &'static str);

impl Doc {
    pub fn name(&self) -> &'static str {
        self.0.split(['(', ' ']).next().unwrap_or("")
    }
}

pub static FUNCTIONS: &[Doc] = &[
    Doc("print(a, b, …)", "Writes the values separated by spaces, then a new line."),
    Doc("len(x) -> Int", "The length of an array, of a hash or of a text."),
    Doc("swap(xs: T[], i: Int, j: Int)", "Exchanges two elements of an array."),
    Doc(
        "int(x) -> Int",
        "The number that a text is, or a number without what follows its point. Fails if the text is anything else.",
    ),
    Doc(
        "float(x) -> Float",
        "The number that a text is, or an integer as a float. Fails if the text is anything else.",
    ),
    Doc("clock() -> Float", "Seconds, to measure a duration."),
    Doc("exit(code: Int)", "Ends the program at once, and leaves `finally` out."),
    Doc(
        "input(question: String) -> String?",
        "One line of the input, or `nil` when there is no more. The question can be left out.",
    ),
    Doc("getenv(name: String) -> String?", "A variable of the environment, or `nil`."),
    Doc("hasenv(name: String) -> Bool", "Is this variable in the environment?"),
    Doc("mkdir_p(path: String)", "Makes a folder, and those above it when they are missing."),
    Doc("fn(x) …", "A block, written as an argument: `xs.reduce(fn(sum, x) sum + x, 0)`."),
    Doc(
        "assert(condition: Bool)",
        "Fails if the condition is false. A last argument can say why it matters, as for all the assertions.",
    ),
    Doc("assert_not(condition: Bool)", "Fails if the condition is true."),
    Doc("assert_eq(a, b)", "Fails if they are different. `b` is what is expected."),
    Doc("assert_ne(a, b)", "Fails if they are the same."),
    Doc("assert_null(x)", "Fails if it is a value."),
    Doc("assert_not_null(x)", "Fails if it is `nil`. The lines after it can use the value."),
    Doc("assert_gt(a, b)", "Fails unless `a` is greater than `b`."),
    Doc("assert_lt(a, b)", "Fails unless `a` is less than `b`."),
    Doc("assert_contains(x, part)", "Fails unless the text or the array has this part in it."),
    Doc("assert_hash_has_key(h, key)", "Fails unless the key is in the hash."),
    Doc(
        "assert_raises(part: String) do … end -> String",
        "Fails unless the block does, with a message that has this part. It gives the message. The part can be left out.",
    ),
];

pub static ARRAY: &[Doc] = &[
    Doc("length -> Int", "The number of elements."),
    Doc("push(x: T)", "Adds an element at the end."),
    Doc("pop -> T", "Removes the last element and gives it."),
    Doc("empty? -> Bool", "Is there no element?"),
    Doc("clear", "Removes all the elements."),
    Doc("first -> T?", "The first element, or `nil` when there is none."),
    Doc("last -> T?", "The last element, or `nil` when there is none."),
    Doc("min -> T?", "The smallest element, or `nil` when there is none."),
    Doc("max -> T?", "The largest element, or `nil` when there is none."),
    Doc("includes?(x: T) -> Bool", "Is this element there?"),
    Doc("index_of(x: T) -> Int", "The first place of this element, or -1."),
    Doc(
        "count(x: T) -> Int",
        "How many times this element is there. With a block, for how many elements it gives `true`.",
    ),
    Doc("take(n: Int) -> T[]", "A new array with the `n` first elements."),
    Doc("drop(n: Int) -> T[]", "A new array without the `n` first elements."),
    Doc(
        "slice(from: Int, to: Int) -> T[]",
        "A new array with the elements from `from` until before `to`, or until the end without it. A negative place counts from the end.",
    ),
    Doc("reverse -> T[]", "A new array, from the last element to the first."),
    Doc("join(between: String) -> String", "One text with all the elements."),
    Doc("sort -> T[]", "A sorted copy."),
    Doc("sort_by { |x| … } -> T[]", "A copy in the order of what the block gives: a number, a `Bool` or a text."),
    Doc("each { |x| … }", "Runs the block for each element."),
    Doc("each_with_index { |x, i| … }", "Runs the block for each element, with its index."),
    Doc("map { |x| … } -> U[]", "An array of what the block gives for each element."),
    Doc("filter { |x| … } -> T[]", "An array of the elements for which the block gives `true`."),
    Doc("reduce(fn(acc, x) …, start) -> U", "One value, built from `start` and each element in turn."),
    Doc("find { |x| … } -> T?", "The first element for which the block gives `true`, or `nil`."),
    Doc("any? { |x| … } -> Bool", "Does the block give `true` for one element?"),
    Doc("all? { |x| … } -> Bool", "Does the block give `true` for all the elements?"),
];
static NUMBERS: &[Doc] = &[
    Doc("sum", "The sum: a `Float` for floats, an `Int` for integers."),
    Doc("dot(other: T[])", "The sum of the products, element by element. Both arrays have the same length."),
];
static NOT_BYTES: &[Doc] =
    &[Doc("to_bytes -> Byte[]", "The bytes of the numbers, as they are in memory. `Float32.from_bytes` reads them.")];
static BYTES: &[Doc] = &[Doc("to_s -> String", "The text that these bytes are.")];
static TEXTS: &[Doc] = &[Doc("push_copy(x: String)", "Adds a copy of a text, made where the array lives.")];
static VECTORS: &[Doc] = &[
    Doc("load(i: Int)", "The elements from `i` on, as a vector."),
    Doc("store(i: Int, v)", "Writes a vector in place of the elements from `i` on."),
];

pub static HASH: &[Doc] = &[
    Doc("length -> Int", "The number of keys."),
    Doc("empty? -> Bool", "Is there no key?"),
    Doc(
        "get(key: K) -> V?",
        "The value of a key, or `nil` when it is missing. `h.get(key, other)` gives `other` instead.",
    ),
    Doc("has_key(key: K) -> Bool", "Is the key there?"),
    Doc("delete(key: K)", "Removes the key, if it is there."),
    Doc("keys -> K[]", "A new array of the keys."),
    Doc("values -> V[]", "A new array of the values."),
    Doc("each { |key, value| … }", "Runs the block for each key, with its value."),
];

pub static TEXT: &[Doc] = &[
    Doc("length -> Int", "The number of characters. It reads the whole text: `bytesize` is known at once."),
    Doc("empty? -> Bool", "Is there nothing in it?"),
    Doc("bytesize -> Int", "The number of bytes."),
    Doc("byte(i: Int) -> Int", "One byte."),
    Doc("byteslice(start: Int, count: Int) -> String", "A part of the text, by bytes."),
    Doc("bytes -> Byte[]", "A new array with its bytes."),
    Doc("split(by: String) -> String[]", "What is between the separators. Without an argument, each space is one."),
    Doc("lines -> String[]", "The lines, without what ends them."),
    Doc("chars -> String[]", "The characters."),
    Doc(
        "substring(from: Int, to: Int) -> String",
        "The characters from `from` until before `to`, or until the end without it. A negative `from` counts from the end.",
    ),
    Doc("trim -> String", "The text without the spaces around it."),
    Doc("lstrip -> String", "The text without the spaces on its left."),
    Doc("rstrip -> String", "The text without the spaces on its right."),
    Doc("delete_prefix(start: String) -> String", "The text without this start, if it has it."),
    Doc("delete_suffix(end: String) -> String", "The text without this end, if it has it."),
    Doc("index_of(part: String) -> Int", "The place of a part, counted in characters, or -1."),
    Doc("count(part: String) -> Int", "How many times a part is in it."),
    Doc("includes?(part: String) -> Bool", "Is this part in it?"),
    Doc("starts_with?(start: String) -> Bool", "Does it start with this?"),
    Doc("ends_with?(end: String) -> Bool", "Does it end with this?"),
    Doc("replace(part: String, by: String) -> String", "The text with `by` in place of each `part`."),
    Doc("upcase -> String", "In capital letters."),
    Doc("downcase -> String", "In small letters."),
    Doc("capitalize -> String", "With a capital letter first, and small ones after."),
    Doc("reverse -> String", "From the last character to the first."),
    Doc(
        "lpad(length: Int, with: String) -> String",
        "The text at the right of `length` characters. Spaces fill the left, or the first character of `with`.",
    ),
    Doc(
        "rpad(length: Int, with: String) -> String",
        "The text at the left of `length` characters. Spaces fill the right, or the first character of `with`.",
    ),
    Doc(
        "to_i -> Int",
        "The integer that the text is, or 0 if it is not a number. `s.to_i(16)` reads another base. `int(s)` fails instead.",
    ),
    Doc("to_f -> Float", "The number that the text is, or 0 if it is not one. `float(s)` fails instead."),
    Doc("ord -> Int", "The number of its first character."),
];

static NUMBER: &[Doc] = &[
    Doc("to_s -> String", "The number as a text. `n.to_s(16)` writes an `Int` in another base."),
    Doc("abs", "The number without its sign."),
    Doc("sqrt", "The square root."),
    Doc("clamp(low, high)", "The number, kept between two others."),
    Doc("pow(n)", "The number to a power. That of an `Int` to an `Int` is an `Int`."),
    Doc("zero? -> Bool", "Is it 0?"),
    Doc("positive? -> Bool", "Is it more than 0?"),
    Doc("negative? -> Bool", "Is it less than 0?"),
    Doc("between?(low, high) -> Bool", "Is it between these two, or one of them?"),
    Doc("to_f16 -> Float16", "The nearest `Float16`."),
];
static INT: &[Doc] = &[
    Doc("to_f -> Float", "The same number as a `Float`."),
    Doc("to_f32 -> Float32", "The nearest `Float32`."),
    Doc("to_byte -> Byte", "Its 8 lowest bits, from 0 to 255."),
    Doc("to_i8 -> Int8", "The same number, from -128 to 127. Fails if it is not one of these."),
    Doc("to_i16 -> Int16", "The same number, from -32768 to 32767. Fails if it is not one of these."),
    Doc("to_i32 -> Int32", "The same number in 32 bits. Fails if it does not fit."),
    Doc("chr -> String", "The character that has this number."),
    Doc("gcd(other: Int) -> Int", "The greatest common divisor."),
    Doc("lcm(other: Int) -> Int", "The least common multiple."),
    Doc("even? -> Bool", "Is it even?"),
    Doc("odd? -> Bool", "Is it odd?"),
];
static FLOAT: &[Doc] = &[
    Doc("to_i -> Int", "The number without what follows its point."),
    Doc(
        "round -> Int",
        "The nearest integer, away from 0 when two are as near. `x.round(2)` is a `Float` with 2 digits after its point.",
    ),
    Doc("floor -> Int", "The integer below."),
    Doc("ceil -> Int", "The integer above."),
    Doc("nan? -> Bool", "Is it not a number, as `0.0 / 0.0`?"),
    Doc("finite? -> Bool", "Is it neither infinite nor `nan`?"),
    Doc("infinite? -> Bool", "Is it infinite?"),
];
static TO_F32: &[Doc] = &[Doc("to_f32 -> Float32", "The nearest `Float32`.")];
static TO_F: &[Doc] = &[Doc("to_f -> Float", "The same number as a `Float`.")];

static LANES: &[Doc] = &[
    Doc("sum -> Float", "The sum of the lanes."),
    Doc("min", "The smallest lane."),
    Doc("max", "The largest lane."),
    Doc("abs", "Each lane without its sign."),
    Doc("sqrt", "The square root of each lane."),
    Doc("to_a", "An array of the lanes."),
];
static TO_I: &[Doc] = &[Doc("to_i -> Int", "The same number as an `Int`.")];
static ENUM: &[Doc] = &[Doc("variant -> String", "The name of its variant.")];
static STRUCT: &[Doc] = &[Doc("with(field: value)", "A copy with other values for these fields.")];
static ANY: &[Doc] = &[
    Doc("to_s -> String", "The value as a text, as `print` shows it."),
    Doc("inspect -> String", "The value as a text, with its texts between quotes."),
];
pub static ABSENT: &[Doc] = &[Doc("nil? -> Bool", "Is there no value?")];
pub static MADE: &[Doc] =
    &[Doc("new(…)", "A value of this type, from those of its fields: in their order, or by name.")];

static MATH: &[Doc] = &[
    Doc("pi -> Float", "3.141592653589793"),
    Doc("e -> Float", "2.718281828459045"),
    Doc("random -> Float", "A number from 0, included, to 1, excluded."),
    Doc("sin(x) -> Float", "The sine of an angle in radians."),
    Doc("cos(x) -> Float", "The cosine of an angle in radians."),
    Doc("tan(x) -> Float", "The tangent of an angle in radians."),
    Doc("asin(x) -> Float", "The angle that has this sine."),
    Doc("acos(x) -> Float", "The angle that has this cosine."),
    Doc("atan(x) -> Float", "The angle that has this tangent."),
    Doc("atan2(y, x) -> Float", "The angle of the point `(x, y)`, from -π to π."),
    Doc("sinh(x) -> Float", "The hyperbolic sine."),
    Doc("cosh(x) -> Float", "The hyperbolic cosine."),
    Doc("tanh(x) -> Float", "The hyperbolic tangent."),
    Doc("exp(x) -> Float", "`e` to the power of `x`."),
    Doc("log(x) -> Float", "The natural logarithm."),
    Doc("log2(x) -> Float", "The logarithm in base 2."),
    Doc("log10(x) -> Float", "The logarithm in base 10."),
    Doc("cbrt(x) -> Float", "The cube root."),
    Doc("hypot(x, y) -> Float", "The length of the vector `(x, y)`."),
];
static FILE: &[Doc] = &[
    Doc("read(path: String) -> String", "All of a file, as one text."),
    Doc("read_part(path: String, from: Int, count: Int) -> String", "`count` bytes of a file, or fewer at its end."),
    Doc("lines(path: String) -> String[]", "The lines of a file."),
    Doc("write(path: String, content)", "Writes a text or a `Byte[]` in place of what was there."),
    Doc("append(path: String, content)", "Writes a text or a `Byte[]` after what was there."),
    Doc("exists(path: String) -> Bool", "Is there a file or a folder of this name?"),
    Doc("is_file(path: String) -> Bool", "Is it a file?"),
    Doc("is_dir(path: String) -> Bool", "Is it a folder?"),
    Doc("size(path: String) -> Int", "The number of bytes of a file."),
    Doc("glob(pattern: String) -> String[]", "The names that match, in order, as `*.csv`."),
    Doc("delete(path: String)", "Removes a file."),
    Doc("rename(path: String, to: String)", "Gives a file another name, or another place."),
    Doc("copy(path: String, to: String)", "Copies a file."),
];
static SYSTEM: &[Doc] = &[
    Doc("argv -> String[]", "The arguments of the program."),
    Doc(
        "status(command: String[]) -> Int",
        "Runs another program, waits for its end and gives its exit code. The first text is its name or its path.",
    ),
    Doc("warn(text: String)", "Writes a text on the error output, then a new line."),
];
static GPU: &[Doc] =
    &[Doc("ready? -> Bool", "Is there a graphics card for the next `gpu for`? If not, the cores will do it.")];
static JSON: &[Doc] = &[
    Doc("parse(text: String) -> T", "The value that a JSON text is, in the type that is needed there, or a `Json`."),
    Doc("stringify(x) -> String", "The value as a JSON text, without spaces."),
];
/// The variants of the enum in `any_json.zs`.
pub static ANY_JSON: &[Doc] = &[
    Doc("Null", "`null`."),
    Doc("Bool(value: Bool)", "`true` or `false`."),
    Doc("Int(value: Int)", "A number without a point or an exponent, which fits in an `Int`."),
    Doc("Float(value: Float)", "Any other number."),
    Doc("String(value: String)", "A text."),
    Doc("Array(items: Json[])", "`[…]`."),
    Doc("Hash(pairs: Hash<String, Json>)", "`{…}`."),
];
static NEW_ARRAY: &[Doc] = &[Doc("new(count: Int, value: T) -> T[]", "An array with `count` times the same value.")];
static NEW_LANES: &[Doc] = &[Doc("new(x)", "The same number in every lane, or one number for each lane.")];
static PACKED: &[Doc] =
    &[Doc("from_bytes(bytes: Byte[]) -> T[]", "The numbers that these bytes are, as `to_bytes` gives them.")];

/// The types that are not declared by a program.
pub static TYPES: &[Doc] = &[
    Doc("Int", "A signed integer of 64 bits."),
    Doc("Float", "A number of 64 bits, IEEE 754."),
    Doc("Bool", "`true` or `false`."),
    Doc("String", "A text in UTF-8, which cannot change."),
    Doc("Byte", "An integer from 0 to 255."),
    Doc("Hash", "`Hash<String, Int>`: a value for each key."),
    Doc("Json", "A JSON value of any shape, to read in a `match`."),
    Doc("Float32", "A number of 32 bits, with about 7 digits."),
    Doc("Int8", "An integer of 8 bits, to store many of them."),
    Doc("Int16", "An integer of 16 bits, to store many of them."),
    Doc("Int32", "An integer of 32 bits, to store many of them."),
    Doc("Float16", "A number of 16 bits, to store many of them."),
    Doc("Float32x8", "8 `Float32` that one instruction computes with."),
    Doc("Floatx4", "4 `Float` that one instruction computes with."),
    Doc("Fn", "`Fn(Int) -> Int`: a block, which only a parameter can hold."),
    Doc("Void", "What a block gives when it gives nothing."),
];
/// What has functions of its own.
pub static OWNERS: &[Doc] = &[
    Doc("Array", "`Array.new(count, value)`: an array of the same value."),
    Doc("Math", "The functions of mathematics."),
    Doc("File", "Reads and writes files."),
    Doc("System", "What is around the program."),
    Doc("GPU", "The graphics card, for `gpu for`."),
    Doc("JSON", "Reads and writes JSON texts."),
];

/// What can be written after `name.`, where `name` is one of these types.
pub fn of_name(name: &str) -> &'static [Doc] {
    match name {
        "Math" => MATH,
        "File" => FILE,
        "System" => SYSTEM,
        "GPU" => GPU,
        "JSON" => JSON,
        "Array" => NEW_ARRAY,
        "Float32x8" | "Floatx4" => NEW_LANES,
        _ if crate::check::packed(name).is_some() => PACKED,
        _ => &[],
    }
}

/// The methods that a value of this type has without a declaration.
pub fn of_type(t: &Ty, of_enum: bool) -> Vec<&'static Doc> {
    let parts: &[&[Doc]] = match t {
        Ty::Opt(_) => &[ABSENT],
        Ty::Array(t) => match **t {
            Ty::Byte => &[ARRAY, NUMBERS, BYTES],
            Ty::Str => &[ARRAY, TEXTS],
            Ty::Float | Ty::Float32 => &[ARRAY, NUMBERS, NOT_BYTES, VECTORS],
            ref t if t.is_number() => &[ARRAY, NUMBERS, NOT_BYTES],
            _ => &[ARRAY],
        },
        Ty::Hash(..) => &[HASH],
        Ty::Str => &[TEXT],
        Ty::Float => &[NUMBER, FLOAT, TO_F32],
        Ty::Float32 | Ty::Float16 => &[NUMBER, FLOAT, TO_F],
        Ty::Int => &[NUMBER, INT],
        t if t.is_number() => &[NUMBER, INT, TO_I],
        Ty::Struct(_) if of_enum => &[ENUM],
        Ty::Struct(_) => &[STRUCT],
        t if t.lanes().is_some() => &[LANES],
        Ty::Bool => &[],
        _ => return Vec::new(),
    };
    let own: Vec<&Doc> = parts.iter().flat_map(|p| p.iter()).collect();
    let all =
        ANY.iter().filter(|a| *t != Ty::Str && !matches!(t, Ty::Opt(_)) && own.iter().all(|o| o.name() != a.name()));
    own.iter().copied().chain(all).collect()
}

/// The method `name` of a value of this type, by any of its names.
pub fn method(t: &Ty, of_enum: bool, name: &str) -> Option<&'static Doc> {
    let usual = match (t, name) {
        (Ty::Array(_), "include?" | "contains?" | "contains") => "includes?",
        (Ty::Array(_), "select") => "filter",
        (Ty::Str, _) => natives::TEXT.iter().find(|m| m.0.contains(&name)).map_or(name, |m| m.0[0]),
        _ => name,
    };
    let more: &[&[Doc]] = if t.is_number() { &[INT, FLOAT, TO_F, TO_F32, TO_I] } else { &[ANY] };
    let mut all = of_type(t, of_enum).into_iter().chain(more.iter().flat_map(|p| p.iter()));
    all.find(|d| d.name() == usual)
}

pub fn named(all: &'static [Doc], name: &str) -> Option<&'static Doc> {
    all.iter().find(|d| d.name() == name)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The names, as the specification lists them.
    fn listing() -> String {
        let other = |of_text: bool, name: &str| match (of_text, name) {
            (true, _) => natives::TEXT.iter().find(|m| m.0[0] == name).map_or(&[][..], |m| &m.0[1..]),
            (_, "includes?") => &["include?", "contains?", "contains"][..],
            (_, "filter") => &["select"][..],
            _ => &[][..],
        };
        let parts: &[(&str, &[&[Doc]])] = &[
            ("Functions", &[FUNCTIONS]),
            ("The types", &[TYPES]),
            ("Any value", &[ANY]),
            ("What can be absent, `T?`", &[ABSENT]),
            ("Arrays, `T[]`", &[NEW_ARRAY, ARRAY]),
            ("Arrays of numbers", &[NUMBERS]),
            ("Arrays of `Float` or `Float32`", &[VECTORS]),
            ("Arrays of `Byte`", &[BYTES]),
            ("Arrays of all the other numbers", &[NOT_BYTES]),
            ("Arrays of `String`", &[TEXTS]),
            ("Hashes, `Hash<K, V>`", &[HASH]),
            ("Texts, `String`", &[TEXT]),
            ("Every number", &[NUMBER]),
            ("Integers", &[INT, TO_I]),
            ("Numbers with a point", &[FLOAT, TO_F, TO_F32]),
            ("Every type of number but `Byte`, as `Float.from_bytes(bytes)`", &[PACKED]),
            ("Vectors, `Float32x8` and `Floatx4`", &[NEW_LANES, LANES]),
            ("Structs", &[MADE, STRUCT]),
            ("Enums", &[ENUM]),
            ("`Math`", &[MATH]),
            ("`File`", &[FILE]),
            ("`System`", &[SYSTEM]),
            ("`JSON`", &[JSON]),
            ("The variants of `Json`", &[ANY_JSON]),
        ];
        let mut out = String::new();
        for (title, docs) in parts {
            out += &format!("### {title}\n\n| Name | Is |\n|---|---|\n");
            for Doc(name, does) in docs.iter().copied().flatten() {
                let also: Vec<String> =
                    other(title.starts_with("Texts"), Doc(name, "").name()).iter().map(|n| format!("`{n}`")).collect();
                let also = if also.is_empty() { String::new() } else { format!(" Also {}.", also.join(", ")) };
                out += &format!("| `{}` | {}{also} |\n", name.replace('|', "\\|"), does.replace('|', "\\|"));
            }
            out += "\n";
        }
        out
    }

    #[test]
    fn the_variants_of_json_are_those_of_its_file() {
        let file = include_str!("any_json.zs");
        let list = file.split("enum Json\n").nth(1).unwrap().split("\nend").next().unwrap();
        let named: Vec<&str> = ANY_JSON.iter().map(|d| d.0).collect();
        assert_eq!(list.lines().map(str::trim).collect::<Vec<_>>(), named);
    }

    /// `ZEUS_WRITE=1 cargo test names` writes the list again.
    #[test]
    fn the_specification_has_all_the_names() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/www/content/specification.md");
        let page = std::fs::read_to_string(path).unwrap();
        let start = page.find("## Names that come with the language\n").expect("the title of the list");
        let start = start + page[start..].find("### ").unwrap_or(0);
        let want = listing();
        if std::env::var_os("ZEUS_WRITE").is_some() {
            std::fs::write(path, format!("{}{}\n", &page[..start], want.trim_end())).unwrap();
        } else {
            assert_eq!(
                page[start..].trim_end(),
                want.trim_end(),
                "`ZEUS_WRITE=1 cargo test names` writes the list again"
            );
        }
    }
}
