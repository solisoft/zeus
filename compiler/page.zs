# The JavaScript around a module of WebAssembly: it makes it look like any other
# one. And what the module gives to it.
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./card.zs"
import "./sources.zs"
import "./writes.zs"
import "./wasm.zs"
import "./c_side.zs"

# The functions of C that JavaScript has too, on 64-bit floats. Those on 32 bits
# have one more letter, `sinf`, and the module rounds what comes back.
def _of_javascript(name: String) -> String?
  same = "acos acosh asin asinh atan atan2 atanh cbrt ceil cos cosh exp expm1 floor hypot"
  more = "log log10 log1p log2 sin sinh tan tanh trunc"
  for one in "#{same} #{more}".split(" ")
    return "Math.#{one}" if name == one or name == one + "f"
  end
  others = {
    "exp2": "(x) => 2 ** x",
    "fabs": "Math.abs",
    "fmod": "(x, y) => x % y",
    # LLVM makes it from a power of 2.
    "ldexp": "(x, n) => x * 2 ** n",
    "pow": "(x, y) => (x === 1 || (x === -1 && Math.abs(y) === Infinity) ? 1 : x ** y)",
    "round": "$round"
  }
  others.get(name) ?? others.get(name.delete_suffix("f"))
end

# ---- what the module gives --------------------------------------------------

const _GIVEN = "
declare ptr @llvm.stacksave.p0()
declare ptr @zs_open(ptr)
declare ptr @zs_before(ptr)
declare void @zs_close(ptr)
declare ptr @zs_given(ptr, i32, i32)
define ptr @\"js:open\"() {
  %s = call ptr @llvm.stacksave.p0()
  %c = call ptr @zs_open(ptr %s)
  ret ptr %c
}
define ptr @\"js:before\"(ptr %c) { %s = call ptr @zs_before(ptr %c) ret ptr %s }
define void @\"js:close\"(ptr %c) { call void @zs_close(ptr %c) ret void }
define ptr @\"js:given\"(ptr %c, i32 %n, i32 %size) {
  %a = call ptr @zs_given(ptr %c, i32 %n, i32 %size)
  ret ptr %a
}
define void @\"js:run\"(ptr %a) { call void @zs_main(ptr %a) ret void }
declare void @zs_product(ptr, i64, i64, i64, i64)
define void @__multi3(ptr %out, i64 %a, i64 %ah, i64 %b, i64 %bh) nounwind {
  call void @zs_product(ptr %out, i64 %a, i64 %ah, i64 %b, i64 %bh)
  ret void
}
"

const _HELPED = "declare ptr @zs_room(i32)
declare void @zs_help(ptr)
define ptr @\"js:room\"(i32 %own) { %r = call ptr @zs_room(i32 %own) ret ptr %r }
define void @\"js:help\"(ptr %room) { call void @zs_help(ptr %room) ret void }
"

# What the module gives to JavaScript, as IR to add to the program. A name that
# starts with `js:` is exported without it.
def page_bridge(m: Module, threads: Bool) -> String
  let out: String[] = [_GIVEN]
  out.push(_HELPED) if threads
  if threads and not card_loops(m).empty?
    out.push("declare ptr @zs_asked()\ndefine ptr @\"js:asked\"() { %a = call ptr @zs_asked() ret ptr %a }\n")
  end
  for f in m.fns
    next if f.kind != FnKind.Export

    let types: String[] = ["ptr"]
    for p in f.params
      types.push(_ir_type(p.ty))
    end
    types.push("ptr")
    let list: String[] = []
    types.each_with_index { |t, i| list.push("#{t} %a#{i}") }
    given = list.join(", ")
    out.push("define void @\"js:zx_#{f.name}\"(#{given}) { call void @\"zx_#{f.name}\"(#{given}) ret void }\n")
  end
  out.join("")
end

def _ir_type(ty: Int) -> String
  case ty
  when INT then "i64"
  when FLOAT then "double"
  when FLOAT32 then "float"
  when BOOL then "i8 zeroext"
  when BYTE then "i8 zeroext"
  when INT8 then "i8 signext"
  when INT16 then "i16 signext"
  when INT32 then "i32"
  else "ptr"
  end
end

# ---- JavaScript -------------------------------------------------------------

const _RESERVED = "arguments await break case catch class const continue debugger default delete do else enum eval
export extends false finally for function if implements import in instanceof interface let new null package
private protected public return static super switch this throw true try typeof undefined var void while with
yield"

# A name of the program, in JavaScript. None of Zeus has a `$`.
def _js_name(name: String) -> String
  return "$" + name if _RESERVED.replace("\n", " ").split(" ").includes?(name)

  name
end

# The array of JavaScript that has the same bytes.
def _js_array(item: Int) -> String
  case item
  when FLOAT then "Float64Array"
  when FLOAT32 then "Float32Array"
  when INT then "BigInt64Array"
  when INT8 then "Int8Array"
  when INT16 then "Int16Array"
  when INT32 then "Int32Array"
  else "Uint8Array"
  end
end

# The view of the memory with the same items.
def _js_kind(item: Int) -> String
  case item
  when FLOAT then "$f64"
  when FLOAT32 then "$f32"
  when INT then "$i64"
  when INT8 then "$i8"
  when INT16 then "$i16"
  when INT32 then "$i32"
  else "$u8"
  end
end

# What checks that a number fits, or "".
def _small(ty: Int) -> String
  case ty
  when BYTE then "$byte"
  when INT8 then "$int8"
  when INT16 then "$int16"
  when INT32 then "$int32"
  else ""
  end
end

def _js_type(m: Module, ty: Int, result: Bool, writes: Bool) -> String
  return "number | bigint" if ty == INT
  return "boolean" if ty == BOOL
  return "number" if number_ty?(ty)
  return "string" if ty == STR
  return "void" unless array_ty?(m.types, ty)

  item = item_ty(m.types, ty)
  plain = "number[]"
  plain = "boolean[]" if item == BOOL
  return plain if result and item == BOOL
  return _js_array(item) if result or writes

  "#{_js_array(item)} | #{plain}"
end

# What the text does not need is left out: from the line `// NAME:` to the line
# `// end of NAME`, for each of these names.
def _without(text: String, names: String[]) -> String
  let out: String[] = []
  parts = _PARTS.split(" ")
  keep = true
  for line in text.lines
    mark = line.lstrip
    if mark.starts_with?("// ")
      mark = mark.delete_prefix("// ")
      if mark.ends_with?(":") and parts.includes?(mark.delete_suffix(":"))
        keep = not names.includes?(mark.delete_suffix(":"))
        next
      elsif mark.starts_with?("end of ") and parts.includes?(mark.delete_prefix("end of "))
        keep = true
        next
      end
    end
    out.push(line + "\n") if keep
  end
  out.join("")
end

const _PARTS = "run try threads card"

# The JavaScript module, next to `NAME.wasm`. `text` is the `wasm.js` that comes
# with the compiler.
def page_module(m: Module, src: Sources, name: String, linked: Linked, text: String) -> String
  let maths: String[] = []
  for w in linked.wanted
    js = _of_javascript(w)
    if js == nil
      why = "is a function of C, and WebAssembly has no C library: only the mathematical ones that"
      throw "`#{w}` #{why} JavaScript has too can be called"
    end
    maths.push("#{w}: #{js}")
  end
  threads = linked.threads
  loops = ready_loops(m)
  let left_out: String[] = []
  left_out.push("card") if loops.empty?
  left_out.push("run") if m.fns[-1].body.empty?
  left_out.push("try") unless linked.tries
  left_out.push("threads") if threads == nil
  o = _without(text, left_out)
  if threads != nil
    o = o.replace("KIND", threads.kind.to_s).replace("PAGES", threads.pages.to_s)
    o = o.replace("STACK_SIZE", WASM_STACK.to_s).replace("OWN_FROM", threads.from.to_s)
    o = o.replace("OWN_SIZE", (threads.to - threads.from).to_s)
  end
  o = _with_card(o, loops) unless loops.empty?
  o = o.replace("PROGRAM", route(src, 0, 0).delete_prefix("./")).replace("NAME", name)
  let out: String[] = [o.replace("/* MATH */", maths.join(", "))]
  for e in exports(m)
    if m.fns[e.fn_].name == "default"
      throw "JavaScript gives another meaning to an export named `default`: choose another name"
    end
    out.push(_page_function(m, e))
  end
  out.join("")
end

# What the part of the card needs: its numbers, which `wasm.c` has too, and the loops.
def _with_card(text: String, loops: ReadyLoop[]) -> String
  out = text.replace("GROUP", GROUP.to_s).replace("SIDE", GROUP_SIDE.to_s)
  out = out.replace("ASKED", "1").replace("DONE", "2").replace("WRONG", "3")
  out = out.replace("SEND", "1").replace("SAVE", "4").replace("BRING", "8").replace("BLANK", "16")
  out = out.replace("PLACES", "1024").replace("USES", "64")
  list = javascript_loops(loops)
  pairs = four_pairs()
  let plain_: String[] = []
  for i in 0...pairs.length / 2
    plain_.push("[\"#{pairs[2 * i]}\", \"#{pairs[2 * i + 1]}\"]") if list.includes?(pairs[2 * i])
  end
  out.replace("PLAIN", "[#{plain_.join(", ")}]").replace("LOOPS", list)
end

# One function of the program, for JavaScript.
def _page_function(m: Module, e: Exported) -> String
  f = m.fns[e.fn_]
  params = f.params.map { |p| _js_name(p.name) }
  let out: String[] = ["\n/**\n * #{signature(m, f)}\n"]
  for i in 0...params.length
    out.push(" * @param {#{_js_type(m, f.params[i].ty, false, e.writes[i])}} #{params[i]}\n")
  end
  me = _js_name(f.name)
  shared = ""
  shared = "export " if me == f.name
  out.push(" * @returns {#{_js_type(m, f.ret, true, false)}}\n */\n")
  out.push("#{shared}function #{me}(#{params.join(", ")}) {\n")
  out.push("  const $c = $wasm.open();\n  try {\n")
  args = ""
  after = ""
  for i in 0...params.length
    p = params[i]
    ty = f.params[i].ty
    if ty == FLOAT or ty == FLOAT32
      args += ", $number(\"#{p}\", #{p})"
    elsif ty == INT
      args += ", $int(\"#{p}\", #{p})"
    elsif _small(ty) != ""
      args += ", #{_small(ty)}(\"#{p}\", #{p})"
    elsif ty == BOOL
      args += ", $bool(\"#{p}\", #{p})"
    elsif ty == STR
      args += ", $text($c, \"#{p}\", #{p})"
    elsif array_ty?(m.types, ty)
      item = item_ty(m.types, ty)
      kind = _js_kind(item)
      if e.writes[i]
        # The function may put its variable in another place.
        at = "$at#{i} = $place($#{i}, 0, #{kind})"
        out.push("    const $#{i} = $given($c, \"#{p}\", #{p}, #{kind}), #{at};\n")
        after += "    $back(#{p}, $at#{i}, #{kind});\n"
        args += ", $#{i}"
      else
        one = _small(item)
        one = "$number" if one == ""
        one = "$int" if item == INT
        one = "$bool" if item == BOOL
        args += ", $given($c, \"#{p}\", #{p}, #{kind}, #{one})"
      end
    end
  end
  out.push("    $wasm.zx_#{f.name}($c + 16#{args}, $c);\n#{after}")
  result = _page_result(m, f.ret)
  out.push("    return #{result};\n") if result != ""
  out.push("  } catch ($e) {\n    throw $failed($e, $wasm.before($c));\n  } finally {\n    $wasm.close($c);\n  }\n}\n")
  out.push("export { #{me} as #{f.name} };\n") if me != f.name
  out.join("")
end

# How JavaScript reads what a function gives, or "" for nothing.
def _page_result(m: Module, ret: Int) -> String
  if array_ty?(m.types, ret)
    item = item_ty(m.types, ret)
    return "Array.from($items($c, $u8), (b) => b === 1)" if item == BOOL

    return "$items($c, #{_js_kind(item)})"
  end
  case ret
  when INT then "$whole($c)"
  when FLOAT then "$one($c, $f64)"
  when FLOAT32 then "$one($c, $f32)"
  when BYTE then "$one($c, $u8)"
  when INT8 then "$one($c, $i8)"
  when INT16 then "$one($c, $i16)"
  when INT32 then "$one($c, $i32)"
  when BOOL then "$one($c, $u8) === 1"
  when STR then "$said($c)"
  else ""
  end
end
