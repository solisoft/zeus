# `zeus context`: what someone needs to change one function, and no more.
import "./ir.zs"
import "./tree.zs"
import "./types.zs"
import "./sources.zs"
import "./c_side.zs"

# What a function does besides giving a value.
def effect_words(e: Effects) -> String[]
  let on: String[] = []
  on.push("prints") if e.prints
  on.push("allocates") if e.allocates
  on.push("calls C") if e.calls_c
  on.push("reads the system") if e.reads_system
  on.push("changes the system") if e.changes_system
  on.push("runs its block") if e.runs_block
  on.push("uses what the library keeps") if e.keeps
  on
end

# The structs a type is made of, in the order they are met.
def _structs_of(m: Module, ty: Int, out: Int[])
  match m.types.forms[ty]
    TyForm.Array(of) => _structs_of(m, of, out),
    TyForm.Opt(of) => _structs_of(m, of, out),
    TyForm.Hash(k, v) => begin
      _structs_of(m, k, out)
      _structs_of(m, v, out)
    end
    TyForm.Struct(n) => begin
      i = n
      # `Stack<Int>` is written as `Stack<T>`.
      if m.structs[n].of >= 0
        i = m.structs[n].of
        m.structs[n].types.each { |t| _structs_of(m, t, out) }
      end
      return if out.includes?(i)

      # What a method returns with the fields it changes is not written.
      out.push(i) unless m.structs[i].name.includes?(".")
      m.structs[i].fields.each { |f| _structs_of(m, f.ty, out) }
    end
    _ => begin
    end
  end
end

# What a function gives to the one who calls it.
def _own_ret(f: TFn) -> Int
  return f.own_ret if f.method

  f.ret
end

# The first line of a function, with the types that the checker found.
def _first_line(m: Module, src: Sources, f: TFn) -> String
  line = ""
  if f.generic
    line = _cut(src, f.at.start, f.head).replace("\n", " ").split(" ").filter { |w| w != "" }.join(" ")
  elsif f.kind == FnKind.Keep
    ty = WRONG
    ty = f.vars[f.keeps[-1].field].ty unless f.keeps.empty?
    line = "#{f.name}: #{ty_name(m, ty)}"
  else
    lead = ""
    lead = "export " if f.kind == FnKind.Export
    lead = "extern " if f.kind == FnKind.Extern
    given = f.params.length
    given -= 1 if f.method
    params = f.params.take(given).map { |p| "#{p.name}: #{ty_name(m, p.ty)}" }
    line = "#{lead}def #{f.name}(#{params.join(", ")})"
    line += " -> #{ty_name(m, _own_ret(f))}" if _own_ret(f) != VOID
  end
  return "pure " + line if f.pure and not line.starts_with?("pure ")

  line
end

def _cut(src: Sources, start: Int, stop: Int) -> String
  src.text.byteslice(start, stop - start)
end

# A version of a generic function stands for the function itself.
def _whole(m: Module, i: Int) -> Int
  return m.fns[i].made_from if m.fns[i].made_from >= 0

  i
end

def _add_once(all: Int[], x: Int)
  all.push(x) unless all.includes?(x)
end

# A struct, with its methods but not their bodies.
def _outline(m: Module, src: Sources, s: Span) -> String
  let out: String[] = []
  at = s.start
  for g in m.fns
    next unless g.method and g.made_from < 0 and s.start < g.at.start and g.at.stop <= s.stop

    out.push(_cut(src, at, g.head))
    at = g.at.stop
  end
  out.push(_cut(src, at, s.stop))
  out.join("")
end

# The lines of a function. A method starts where its struct puts it.
def _body(src: Sources, at: Span) -> String
  margin = place(src, at.start).column - 1
  lines = _cut(src, at.start, at.stop).split("\n").map { |l| _without_margin(l, margin) }
  lines.join("\n")
end

def _without_margin(line: String, margin: Int) -> String
  return line if line.bytesize < margin or line.byteslice(0, margin).trim != ""

  line.byteslice(margin, line.bytesize - margin)
end

def _or_nothing(all: String[], between: String) -> String
  return "nothing" if all.empty?

  all.join(between)
end

def _list(all: String[]) -> String
  "[" + all.map { |s| JSON.stringify(s) }.join(",") + "]"
end

# What there is to know of the function `name`, or `nil` without one.
def context(m: Module, src: Sources, name: String, json: Bool) -> String?
  last = m.fns.length - 1
  found = -1
  # Two files can have a private function of this name: the first file wins.
  first = src.files.length
  for i in 0...last
    f = m.fns[i]
    next unless f.name == name or f.kind == FnKind.Keep and f.name == maker(name)

    file = file_at(src, f.at.start)
    if file < first
      first = file
      found = i
    end
  end
  return nil if found < 0

  f = m.fns[found]
  path = src.files[first].path
  e = f.effects
  changes = f.changes.map { |c| "@" + c }
  for v in m.fns
    next if v.made_from != found

    e.prints = e.prints or v.effects.prints
    e.allocates = e.allocates or v.effects.allocates
    e.calls_c = e.calls_c or v.effects.calls_c
    e.reads_system = e.reads_system or v.effects.reads_system
    e.changes_system = e.changes_system or v.effects.changes_system
    e.keeps = e.keeps or v.effects.keeps
    for c in v.changes
      changes.push("@" + c) unless changes.includes?("@" + c)
    end
  end
  let called: Int[] = []
  f.calls.each { |c| _add_once(called, _whole(m, c)) }
  # `==` on arrays is a call to the compiler, and nobody wrote one.
  called = called.filter { |c| not m.fns[c].name.starts_with?("(") }
  let parts: Int[] = []
  for i in [found] + called
    m.fns[i].params.each { |p| _structs_of(m, p.ty, parts) }
    _structs_of(m, _own_ret(m.fns[i]), parts)
  end
  f.vars.each { |v| _structs_of(m, v.ty, parts) }
  let callers: Int[] = []
  for i in 0..last
    _add_once(callers, _whole(m, i)) if m.fns[i].calls.any? { |c| _whole(m, c) == found }
  end
  calls = called.map { |c| _first_line(m, src, m.fns[c]) }
  by = callers.map { |c| m.fns[c].name }
  structs = parts.map { |s| _outline(m, src, m.structs[s].at) }
  body = _body(src, f.at)
  if json
    o = "{\"function\":#{JSON.stringify(name)},\"file\":#{JSON.stringify(path)}"
    o += ",\"signature\":#{JSON.stringify(_first_line(m, src, f))},\"effects\":#{effects_json(e)}"
    o += ",\"changes\":#{_list(changes)},\"source\":#{JSON.stringify(body)},\"calls\":#{_list(calls)}"
    return o + ",\"called_by\":#{_list(by)},\"structs\":#{_list(structs)}}"
  end

  let out: String[] = []
  out.push("# in #{path}\n") if first > 0
  effects = effect_words(e).join(", ")
  effects = "none" if effects.empty?
  out.push("# effects: #{effects}\n")
  out.push("# changes: #{changes.join(", ")}\n") unless changes.empty?
  out.push("# called by: #{_or_nothing(by, ", ")}\n")
  out.push("# calls: #{_or_nothing(calls, "\n#        ")}\n\n")
  structs.each { |s| out.push("#{s}\n\n") }
  out.push("#{body}\n")
  out.join("")
end
