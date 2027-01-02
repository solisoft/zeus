# What an editor asks the checker: what each name stands for, and what could be written
# where the cursor is.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./sources.zs"
import "./state.zs"
import "./structs.zs"
import "./choose.zs"
import "./exprs.zs"
import "./kept.zs"
import "./docs.zs"
import "./names.zs"

# The name `name`, written at `at`, is what is declared at `to`.
def note(c: Checker, at: Span, name: String, kind: NameKind, to: Span)
  _note_doc(c, at, name, kind, -1, to) if c.notes.on
end

# The versions of a function are the same text, and what the compiler writes itself has
# the place of something else.
def _note_doc(c: Checker, at: Span, name: String, kind: NameKind, doc: Int, to: Span)
  return if c.now[0].current >= 0 or at.stop > c.src.text.bytesize or text_at(c, at) != name

  c.notes.uses.push(NameUse.new(at, kind, doc, to))
end

def note_variable(c: Checker, v: Int, at: Span)
  return unless c.notes.on

  one = c.vars[v]
  # `self` is not declared.
  return if one.at.stop == 0

  kind = NameKind.Variable
  kind = NameKind.Parameter if one.set_by == SetBy.Caller
  note(c, at, one.name, kind, one.at)
end

# A name of one of these lists.
def note_known(c: Checker, at: Span, name: String, lists: String)
  return unless c.notes.on

  doc = doc_named(c.notes.docs, lists, name)
  _note_doc(c, at, name, NameKind.Known, doc, no_span()) if doc >= 0
end

# The method `name` of a type that no program declares.
def note_method(c: Checker, ty: Int, at: Span, name: String)
  return unless c.notes.on

  doc = doc_of_method(c.notes.docs, c.m.types, c.natives, ty, enum?(c, ty), name)
  _note_doc(c, at, name, NameKind.Known, doc, no_span()) if doc >= 0
end

def note_struct(c: Checker, s: Int, at: Span)
  return unless c.notes.on

  decl = c.decls[origin(c, s)]
  # `Json` is in a file that nobody can open.
  if own?(c, Span.new(decl.start, decl.stop))
    note_type(c, decl.name.text, at)
    return
  end
  kind = NameKind.Struct
  kind = NameKind.Enum if decl.variants != nil
  note(c, at, decl.name.text, kind, name_at(decl.name))
end

# The field `i` of a struct that the program declares.
def note_field(c: Checker, s: Int, i: Int, at: Span)
  return unless c.notes.on

  o = origin(c, s)
  return if o >= c.decls.length or i >= c.decls[o].fields.length

  f = c.decls[o].fields[i]
  note(c, at, f.name, NameKind.Field, Span.new(f.start, f.stop))
end

def note_variant(c: Checker, s: Int, k: Int, at: Span)
  return unless c.notes.on

  decl = c.decls[origin(c, s)]
  list = decl.variants
  return if list == nil or k >= list.length

  name = list[k].name
  if own?(c, Span.new(decl.start, decl.stop))
    note_known(c, at, name.text, "ANY_JSON")
  else
    note(c, at, name.text, NameKind.Variant, name_at(name))
  end
end

# The names in `Point.new(x: 1)`, `p.with(x: 2)` and `Shape.Circle(r: 1)`.
def note_arguments(c: Checker, s: Int, maker_: String, args: Arg[])
  return unless c.notes.on

  decl = c.decls[origin(c, s)]
  return if own?(c, Span.new(decl.start, decl.stop))

  fields = decl.fields
  for v in decl.variants ?? []
    if v.name.text == maker_
      fields = v.fields
      break
    end
  end
  for a in args
    name = a.name
    next if name == nil

    f = fields.find { |f| f.name == name.text }
    note(c, name_at(name), name.text, NameKind.Field, Span.new(f.start, f.stop)) if f != nil
  end
end

# The name of a type, which may come with the language.
def note_type(c: Checker, name: String, at: Span)
  return unless c.notes.on

  doc = doc_named(c.notes.docs, "TYPES OWNERS", name)
  _note_doc(c, at, name, NameKind.KnownType, doc, no_span()) if doc >= 0
end

# `T`, in what is declared for any type.
def note_named(c: Checker, name: String, at: Span)
  return unless c.notes.on

  for f in c.fns
    if f.start <= at.start and at.stop <= f.stop
      _note_generic(c, f.generics, name, at)
      return
    end
  end
  for d in c.decls
    if d.start <= at.start and at.stop <= d.stop
      _note_generic(c, d.generics, name, at)
      return
    end
  end
end

def _note_generic(c: Checker, all: Name[], name: String, at: Span)
  one = all.find { |n| n.text == name }
  note(c, at, name, NameKind.Type, name_at(one)) if one != nil
end

# The types that the variables of a function have in the end.
def note_types(c: Checker)
  return if not c.notes.on or c.now[0].current >= 0

  for v in c.vars
    c.notes.types[v.at.start] = called(c, v.ty) if v.at.stop > 0
  end
end

# The declarations are uses too: what an editor shows of them is the same.
def note_declarations(c: Checker, prog: Program)
  for f in prog.fns
    kind = NameKind.Function
    kind = NameKind.Method if f.owner != nil
    kind = NameKind.Variable if f.kind == FnKind.Keep
    at = name_at(f.name)
    note(c, at, text_at(c, at), kind, at)
  end
  for one in prog.consts
    note(c, name_at(one.name), one.name.text, NameKind.Constant, name_at(one.name))
  end
  for d in prog.structs
    kind = NameKind.Struct
    kind = NameKind.Enum if d.variants != nil
    note(c, name_at(d.name), d.name.text, kind, name_at(d.name))
    _note_fields(c, d.fields)
    for v in d.variants ?? []
      note(c, name_at(v.name), v.name.text, NameKind.Variant, name_at(v.name))
      _note_fields(c, v.fields)
    end
    _note_types_of(c, d.generics, 0)
  end
  for f in prog.fns
    _note_types_of(c, f.generics, f.outer)
  end
end

def _note_fields(c: Checker, fields: Param[])
  for f in fields
    at = Span.new(f.start, f.stop)
    note(c, at, f.name, NameKind.Field, at)
  end
end

def _note_types_of(c: Checker, all: Name[], first: Int)
  for i in first...all.length
    note(c, name_at(all[i]), all[i].text, NameKind.Type, name_at(all[i]))
  end
end

# ---- what could be written here ---------------------------------------------

def _wants?(c: Checker, name: String) -> Bool
  c.notes.on and name == CURSOR and c.now[0].current < 0 and not c.notes.offered[0]
end

# Keeps them, and only the first one of each name.
def _offer(c: Checker, all: Offer[])
  let seen: Hash<String, Bool> = {}
  for o in all
    c.notes.offers.push(o) unless seen.has_key(o.name)
    seen[o.name] = true
  end
  c.notes.offered[0] = true
end

def _offer_docs(c: Checker, docs: Int[], kind: NameKind) -> Offer[]
  d = c.notes.docs
  docs.map { |i| Offer.new(d.names[i], kind, i, d.shows[i], no_span()) }
end

# After the dot of a value of type `ty`.
def offer_members(c: Checker, ty: Int, name: String)
  return unless _wants?(c, name)

  d = c.notes.docs
  let all: Offer[] = []
  # It has to be tested first, and then it is what it holds.
  if opt?(c.m.types, ty)
    for one in _offer_docs(c, docs_of_type(d, c.m.types, ty, false), NameKind.Known)
      all.push(one)
    end
    ty = inner_or_self(c, ty)
  end
  s = struct_id(c, ty)
  if s >= 0
    o = origin(c, s)
    decl = c.decls[o]
    if decl.variants == nil
      fields = c.m.structs[s].fields
      for i in 0...[decl.fields.length, fields.length].min
        f = decl.fields[i]
        shows = "#{f.name}: #{called(c, fields[i].ty)}"
        all.push(Offer.new(f.name, NameKind.Field, -1, shows, Span.new(f.start, f.stop)))
      end
    end
    own = c.methods.filter { |m| m.owner == o }.map { |m| m.sig }.sort
    for i in own
      all.push(_of_function(c, c.fns[i], NameKind.Method))
    end
  end
  for one in _offer_docs(c, docs_of_type(d, c.m.types, ty, enum?(c, ty)), NameKind.Known)
    all.push(one)
  end
  _offer(c, all)
end

def _of_function(c: Checker, f: FnDecl, kind: NameKind) -> Offer
  Offer.new(f.name.text, kind, -1, text_at(c, Span.new(f.start, f.head)), name_at(f.name))
end

# After the dot of a type: of the struct `s`, or of one that comes with the language.
def offer_made(c: Checker, ty: String, s: Int, name: String)
  return unless _wants?(c, name)

  if s < 0
    _offer(c, _offer_docs(c, docs_of(c.notes.docs, after_name_of(ty)), NameKind.Known))
    return
  end
  decl = c.decls[origin(c, s)]
  list = decl.variants
  if list == nil
    shows = "new(#{_fields_text(c, decl.fields)})"
    _offer(c, [Offer.new("new", NameKind.Method, -1, shows, name_at(decl.name))])
  elsif own?(c, Span.new(decl.start, decl.stop))
    _offer(c, _offer_docs(c, docs_of(c.notes.docs, "ANY_JSON"), NameKind.Known))
  else
    let all: Offer[] = []
    for v in list
      shows = v.name.text
      shows = "#{shows}(#{_fields_text(c, v.fields)})" unless v.fields.empty?
      all.push(Offer.new(v.name.text, NameKind.Variant, -1, shows, name_at(v.name)))
    end
    _offer(c, all)
  end
end

def _fields_text(c: Checker, fields: Param[]) -> String
  fields.map { |f| text_at(c, Span.new(f.start, type_at(c, f.ty).stop)) }.join(", ")
end

# Where a type is wanted.
def offer_types(c: Checker, name: String, from: Span)
  _offer(c, _types_seen(c, from)) if _wants?(c, name)
end

def _types_seen(c: Checker, from: Span) -> Offer[]
  let all: Offer[] = []
  for name in c.now[0].generics.map { |g| g.name }.sort
    all.push(Offer.new(name, NameKind.Type, -1, name, no_span()))
  end
  # A program can have a `Json` of its own.
  own = false
  for d in c.decls
    at = Span.new(d.start, d.stop)
    next if own?(c, at)

    own = true if d.name.text == "Json"
    next unless sees?(c, from, at, false)

    kind = NameKind.Struct
    word = "struct"
    if d.variants != nil
      kind = NameKind.Enum
      word = "enum"
    end
    all.push(Offer.new(d.name.text, kind, -1, "#{word} #{d.name.text}", name_at(d.name)))
  end
  for one in _offer_docs(c, docs_of(c.notes.docs, "TYPES"), NameKind.KnownType)
    all.push(one) unless own and one.name == "Json"
  end
  all
end

# Where a value or a statement is wanted.
def offer_values(c: Checker, name: String, from: Span)
  return unless _wants?(c, name)

  let all: Offer[] = []
  # The names of the block come first, then those of each block around.
  stop = c.bound.length
  for i in 1..c.scopes.length
    start = c.scopes[c.scopes.length - i]
    for n in c.bound.slice(start, stop).map { |b| b.name }.sort
      v = _var_in(c, n, stop)
      one = c.vars[v]
      next if one.at.stop == 0 and n != "self"

      kind = NameKind.Variable
      kind = NameKind.Parameter if one.set_by == SetBy.Caller
      all.push(Offer.new(n, kind, -1, "#{n}: #{called(c, one.ty)}", one.at))
    end
    stop = start
  end
  for n in kept_names(c, from)
    k = c.kept.find { |k| k.name == n and sees?(c, from, k.at, n.starts_with?("_")) }
    all.push(Offer.new(n, NameKind.Variable, -1, "#{n}: #{called(c, k.ty)}", k.at)) if k != nil
  end
  for i in 0...[c.fns.length, c.sigs.length].min
    f = c.fns[i]
    n = f.name.text
    next if f.owner != nil or n.includes?("(") or n.includes?(" ")

    all.push(_of_function(c, f, NameKind.Function)) if sees?(c, from, c.sigs[i].at, n.starts_with?("_"))
  end
  for k in c.consts.sort_by { |k| k.at.start }
    next unless sees?(c, from, k.at, k.name.starts_with?("_"))

    shows = line_text(c.src, line_at(c.src, k.at.start)).trim
    all.push(Offer.new(k.name, NameKind.Constant, -1, shows, k.at))
  end
  docs = c.notes.docs
  for one in _offer_docs(c, docs_of(docs, "FUNCTIONS"), NameKind.Known)
    all.push(one)
  end
  for one in _types_seen(c, from)
    all.push(one)
  end
  for one in _offer_docs(c, docs_of(docs, "OWNERS"), NameKind.KnownType)
    all.push(one)
  end
  _offer(c, all)
end

# The variable that a name stood for before the place `stop` of `c.bound`.
def _var_in(c: Checker, name: String, stop: Int) -> Int
  for i in stop...c.bound.length
    return c.bound[i].before if c.bound[i].name == name
  end
  lookup(c, name)
end
