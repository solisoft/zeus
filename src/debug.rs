//! What a debugger or a profiler reads: which line an instruction comes from,
//! and where the variables are. LLVM turns these nodes into DWARF.

use std::collections::HashMap;
use std::fmt::Write;

use crate::diag::Span;
use crate::ir::*;
use crate::source::Sources;

/// The first numbers are for the kinds of memory, see `TBAA`.
const UNIT: usize = 100;
const NO_TYPES: usize = 101;
const FILES: usize = 110;

pub struct Debug {
    next: usize,
    /// Nodes for every unit: the files and the types.
    shared: String,
    types: HashMap<String, usize>,
    /// The nodes of the function being written.
    nodes: String,
    scope: usize,
    places: HashMap<(usize, usize, usize), usize>,
    declared: Vec<bool>,
    /// How many of them are arguments.
    args: usize,
}

/// What a block interrupts.
pub struct Outer {
    scope: usize,
    places: HashMap<(usize, usize, usize), usize>,
    declared: Vec<bool>,
    args: usize,
}

impl Debug {
    pub fn new(src: &Sources) -> Self {
        let mut shared = String::from("!llvm.dbg.cu = !{!100}\n!llvm.module.flags = !{!102, !103}\n");
        let _ = writeln!(
            shared,
            "!{UNIT} = distinct !DICompileUnit(language: DW_LANG_C99, file: !{FILES}, producer: \"zeus {}\", \
             isOptimized: true, runtimeVersion: 0, emissionKind: FullDebug, nameTableKind: None)\n\
             !{NO_TYPES} = !DISubroutineType(types: !{{null}})\n\
             !102 = !{{i32 2, !\"Debug Info Version\", i32 3}}\n!103 = !{{i32 7, !\"Dwarf Version\", i32 5}}",
            env!("CARGO_PKG_VERSION")
        );
        let folder = std::env::current_dir().map_or(String::new(), |d| d.display().to_string());
        for (i, f) in src.files.iter().enumerate() {
            let (name, folder) = (quoted(&f.path), quoted(&folder));
            let _ = writeln!(shared, "!{} = !DIFile(filename: {name}, directory: {folder})", FILES + i);
        }
        Debug {
            next: FILES + src.files.len(),
            shared,
            types: HashMap::new(),
            nodes: String::new(),
            scope: 0,
            places: HashMap::new(),
            declared: Vec::new(),
            args: 0,
        }
    }

    pub fn shared(&self) -> &str {
        &self.shared
    }
    /// The nodes made since the last time.
    pub fn take(&mut self) -> String {
        std::mem::take(&mut self.nodes)
    }

    fn node(&mut self, text: &str) -> usize {
        self.next += 1;
        let _ = writeln!(self.nodes, "!{} = {text}", self.next);
        self.next
    }

    /// Starts a function, and gives the node to attach to it.
    pub fn function(&mut self, f: &Func, src: &Sources) -> usize {
        let (file, line) = (FILES + src.file(f.span.start), src.at(f.span.start).1);
        let name = quoted(&f.name);
        self.scope = self.node(&format!(
            "distinct !DISubprogram(name: {name}, scope: !{file}, file: !{file}, line: {line}, type: !{NO_TYPES}, \
             scopeLine: {line}, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !{UNIT})"
        ));
        self.places.clear();
        self.declared = vec![false; f.vars.len()];
        self.args = f.params.len();
        self.scope
    }
    /// Starts a block that is compiled as a function. Give back the second part
    /// to `back`.
    pub fn block(&mut self, f: &Func, at: Span, src: &Sources) -> (usize, Outer) {
        let (_, line, _) = src.at(at.start);
        let (file, name) = (FILES + src.file(at.start), quoted(&format!("block in {}", f.name)));
        let node = self.node(&format!(
            "distinct !DISubprogram(name: {name}, scope: !{file}, file: !{file}, line: {line}, type: !{NO_TYPES}, \
             scopeLine: {line}, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !{UNIT})"
        ));
        let outer = Outer {
            scope: std::mem::replace(&mut self.scope, node),
            places: std::mem::take(&mut self.places),
            declared: std::mem::replace(&mut self.declared, vec![false; f.vars.len()]),
            args: std::mem::take(&mut self.args),
        };
        (node, outer)
    }
    pub fn back(&mut self, outer: Outer) {
        (self.scope, self.places) = (outer.scope, outer.places);
        (self.declared, self.args) = (outer.declared, outer.args);
    }
    /// Enters a block, whose variables end with it. Give back what this
    /// returns to `leave`.
    pub fn enter(&mut self, at: Span, src: &Sources) -> usize {
        let (_, line, col) = src.at(at.start);
        let (file, outer) = (FILES + src.file(at.start), self.scope);
        self.scope = self
            .node(&format!("distinct !DILexicalBlock(scope: !{outer}, file: !{file}, line: {line}, column: {col})"));
        outer
    }
    pub fn leave(&mut self, outer: usize) {
        self.scope = outer;
    }
    /// The node of a position in the current block.
    pub fn place(&mut self, offset: usize, src: &Sources) -> usize {
        let (_, line, col) = src.at(offset);
        if let Some(&n) = self.places.get(&(line, col, self.scope)) {
            return n;
        }
        let n = self.node(&format!("!DILocation(line: {line}, column: {col}, scope: !{})", self.scope));
        self.places.insert((line, col, self.scope), n);
        n
    }
    /// The node of a variable, the first time the variable is met.
    pub fn variable(&mut self, m: &Module, f: &Func, v: usize, at: Span, src: &Sources) -> Option<usize> {
        if std::mem::replace(&mut self.declared[v], true) {
            return None;
        }
        let (_, line, _) = src.at(at.start);
        let (file, ty) = (FILES + src.file(at.start), self.ty(m, &f.vars[v].ty));
        let arg = if v < self.args { format!("arg: {}, ", v + 1) } else { String::new() };
        let name = quoted(&f.vars[v].name);
        let scope = self.scope;
        Some(self.node(&format!(
            "!DILocalVariable(name: {name}, {arg}scope: !{scope}, file: !{file}, line: {line}, type: !{ty})"
        )))
    }

    // ---- types --------------------------------------------------------------

    fn shared_node(&mut self, id: usize, text: &str) -> usize {
        let _ = writeln!(self.shared, "!{id} = {text}");
        id
    }
    fn new_id(&mut self) -> usize {
        self.next += 1;
        self.next
    }
    fn pointer(&mut self, to: usize) -> usize {
        let id = self.new_id();
        self.shared_node(id, &format!("!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !{to}, size: 64)"))
    }
    /// A type made of `(name, type, offset in bytes)`.
    fn composite(&mut self, id: usize, name: &str, size: usize, members: &[(String, usize, usize, usize)]) {
        let mut list = Vec::new();
        for (name, ty, size, at) in members {
            let member = self.new_id();
            let (name, size, at) = (quoted(name), size * 8, at * 8);
            self.shared_node(
                member,
                &format!(
                    "!DIDerivedType(tag: DW_TAG_member, name: {name}, scope: !{id}, baseType: !{ty}, size: {size}, \
                     offset: {at})"
                ),
            );
            list.push(format!("!{member}"));
        }
        let (name, size, list) = (quoted(name), size * 8, list.join(", "));
        self.shared_node(
            id,
            &format!(
                "distinct !DICompositeType(tag: DW_TAG_structure_type, name: {name}, size: {size}, \
                 elements: !{{{list}}})"
            ),
        );
    }

    fn ty(&mut self, m: &Module, t: &Ty) -> usize {
        let name = m.ty_name(t);
        if let Some(&id) = self.types.get(&name) {
            return id;
        }
        // Known before its parts are: an array of a struct can be inside it.
        let id = self.new_id();
        self.types.insert(name.clone(), id);
        let basic =
            |bits: usize, code: &str| format!("!DIBasicType(name: \"{name}\", size: {bits}, encoding: DW_ATE_{code})");
        match t {
            Ty::Float => self.shared_node(id, &basic(64, "float")),
            Ty::Float32 => self.shared_node(id, &basic(32, "float")),
            Ty::Bool => self.shared_node(id, &basic(8, "boolean")),
            Ty::Byte => self.shared_node(id, &basic(8, "unsigned")),
            Ty::Int8 => self.shared_node(id, &basic(8, "signed")),
            Ty::Int16 => self.shared_node(id, &basic(16, "signed")),
            Ty::Int32 => self.shared_node(id, &basic(32, "signed")),
            Ty::Float16 => self.shared_node(id, &basic(16, "float")),
            Ty::Float32x8 | Ty::Floatx4 => {
                let (lane, count) = t.lanes().unwrap_or((Ty::Float, 0));
                let (lane, range) = (self.ty(m, &lane), self.new_id());
                self.shared_node(range, &format!("!DISubrange(count: {count})"));
                let node = format!(
                    "!DICompositeType(tag: DW_TAG_array_type, baseType: !{lane}, size: 256, flags: DIFlagVector, elements: !{{!{range}}})"
                );
                self.shared_node(id, &node)
            }
            Ty::Str => {
                let char = self.new_id();
                self.shared_node(char, "!DIBasicType(name: \"char\", size: 8, encoding: DW_ATE_signed_char)");
                let (text, int) = (self.pointer(char), self.ty(m, &Ty::Int));
                self.composite(id, &name, 16, &[("ptr".into(), text, 8, 0), ("length".into(), int, 8, 8)]);
                id
            }
            Ty::Array(of) => {
                let (of, int) = (self.ty(m, of), self.ty(m, &Ty::Int));
                let (data, header) = (self.pointer(of), self.new_id());
                self.composite(header, &name, 32, &[("data".into(), data, 8, 0), ("length".into(), int, 8, 8)]);
                self.shared_node(
                    id,
                    &format!("!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !{header}, size: 64)"),
                )
            }
            Ty::Hash(k, v) => {
                let (pair, header) = (self.new_id(), self.new_id());
                let parts =
                    [("there".to_string(), Ty::Int), ("key".into(), (**k).clone()), ("value".into(), (**v).clone())];
                self.fields(m, pair, "pair", &parts);
                let (pairs, int) = (self.pointer(pair), self.ty(m, &Ty::Int));
                let members =
                    [("pairs".into(), pairs, 8, 0), ("used".into(), int, 8, 8), ("length".into(), int, 8, 48)];
                self.composite(header, &name, 64, &members);
                self.shared_node(
                    id,
                    &format!("!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !{header}, size: 64)"),
                )
            }
            Ty::Struct(s) if !m.structs[*s].variants.is_empty() => {
                let decl = &m.structs[*s];
                let mut list = Vec::new();
                for (k, v) in decl.variants.iter().enumerate() {
                    let one = self.new_id();
                    let text = format!("!DIEnumerator(name: {}, value: {k}, isUnsigned: true)", quoted(&v.name));
                    list.push(format!("!{}", self.shared_node(one, &text)));
                }
                let byte = self.ty(m, &Ty::Byte);
                let kind = self.new_id();
                let (list, title) = (list.join(", "), quoted(&format!("{name}.variant")));
                self.shared_node(
                    kind,
                    &format!(
                        "!DICompositeType(tag: DW_TAG_enumeration_type, name: {title}, baseType: !{byte}, size: 8, \
                         elements: !{{{list}}})"
                    ),
                );
                self.fields_of(m, id, &name, &decl.fields, Some(kind));
                id
            }
            Ty::Struct(s) => {
                self.fields(m, id, &name, &m.structs[*s].fields);
                id
            }
            Ty::Opt(t) => {
                self.fields(m, id, &name, &[("there".into(), Ty::Bool), ("value".into(), (**t).clone())]);
                id
            }
            _ => self.shared_node(id, &basic(64, "signed")),
        }
    }

    fn fields(&mut self, m: &Module, id: usize, name: &str, fields: &[(String, Ty)]) {
        self.fields_of(m, id, name, fields, None);
    }

    /// `kind` is the type of the first one, for an enum.
    fn fields_of(&mut self, m: &Module, id: usize, name: &str, fields: &[(String, Ty)], mut kind: Option<usize>) {
        let (places, size, _) = layout(m, fields);
        let mut members = Vec::new();
        for ((name, t), (at, size)) in fields.iter().zip(places) {
            let ty = kind.take().unwrap_or_else(|| self.ty(m, t));
            members.push((name.clone(), ty, size, at));
        }
        self.composite(id, name, size, &members);
    }
}

/// How LLVM lays out a struct, in bytes: the place and the size of each field,
/// then the size and the alignment of the whole.
fn layout(m: &Module, fields: &[(String, Ty)]) -> (Vec<(usize, usize)>, usize, usize) {
    let (mut places, mut end, mut align) = (Vec::new(), 0usize, 1);
    for (_, t) in fields {
        let (size, a) = match t {
            Ty::Float32 | Ty::Int32 => (4, 4),
            Ty::Int16 | Ty::Float16 => (2, 2),
            Ty::Bool | Ty::Byte | Ty::Int8 => (1, 1),
            Ty::Str => (16, 8),
            Ty::Float32x8 => (32, 4),
            Ty::Floatx4 => (32, 8),
            Ty::Struct(s) => {
                let (_, size, a) = layout(m, &m.structs[*s].fields);
                (size, a)
            }
            Ty::Opt(t) => {
                let (_, size, a) = layout(m, &[(String::new(), Ty::Bool), (String::new(), (**t).clone())]);
                (size, a)
            }
            _ => (8, 8),
        };
        let at = end.next_multiple_of(a);
        places.push((at, size));
        end = at + size;
        align = align.max(a);
    }
    (places, end.next_multiple_of(align), align)
}

/// A name as LLVM reads it.
fn quoted(name: &str) -> String {
    let mut out = String::from("\"");
    for b in name.bytes() {
        match b {
            b'"' | b'\\' | 0..32 | 127.. => out.push_str(&format!("\\{b:02X}")),
            _ => out.push(b as char),
        }
    }
    out + "\""
}
