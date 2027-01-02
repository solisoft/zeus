# From a checked module to a file on disk: writes the IR and the C around it, and
# hands both to clang.
import "./ir.zs"
import "./card.zs"
import "./sources.zs"
import "./gen.zs"
import "./units.zs"
import "./writes.zs"
import "./wasm.zs"
import "./page.zs"
import "./c_side.zs"
import "./host.zs"

# The C that is part of every program.
const _SHARED = "runtime.h core.c keep.c team.c card.c vulkan.c text.c letters.h posix.c windows.c powers.h"
const _OF_WASM = "wasm.c workers.c"

# What every engine has since 2021, except that Safari waited for 2023.
const _WASM_TARGET = "--target=wasm32-unknown-unknown -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint
-mmutable-globals"
# For a program with a parallel loop.
const _WASM_THREADS = "-matomics -ftls-model=local-exec"

# A processor keeps its code by lines of 64 bytes, and a short loop across one
# more of these can take a third longer. Without this it depends on what comes
# before.
const _FAST = "-O2 -falign-loops=64"
# So that the linker can leave out the functions that a program does not use.
const _SECTIONS = "-ffunction-sections -fdata-sections"

def _words(text: String) -> String[]
  text.replace("\n", " ").split(" ")
end

# The words for clang when it makes WebAssembly.
def _wasm_words(threads: Bool) -> String[]
  words = _words(_WASM_TARGET)
  words = words + _words(_WASM_THREADS) if threads
  words
end

struct Wanted
  # The folder of `prelude.zs` and of the runtime.
  own: String
  overflow: Bool
  # Use every instruction of this processor.
  native: Bool
  lib: Bool
  debug: Bool
  fast: Bool
end

# A file for clang, and where its object is kept, or "".
struct ForClang
  file: String
  args: String[]
  kept: String
end

def write_file(path: String, text: String)
  try
    File.write(path, text)
  catch e
    throw "cannot write #{path}: #{io_error(e)}"
  end
end

# The C of the runtime, in the order of its names.
def runtime_texts(own: String, names: String[]) -> String[]
  names.map { |name| File.read("#{own}/runtime/#{name}") }
end

def host_for(own: String) -> Host
  new_host(runtime_texts(own, _words(_SHARED)))
end

def _write_runtime(h: Host, own: String, names: String[])
  for name in names
    File.copy("#{own}/runtime/#{name}", "#{h.folder}/#{name}")
  end
end

# The processor that `--native` compiles for, or "" when nothing says it.
def _processor -> String
  return "" unless File.is_file("/proc/cpuinfo")

  says = ["vendor_id", "cpu family", "model", "flags", "Features", "CPU ", "isa"]
  let one: String[] = []
  for line in File.lines("/proc/cpuinfo")
    break if line.empty?

    one.push(line) if says.any? { |s| line.starts_with?(s) }
  end
  one.join("\n")
end

# What an object is made of, besides its text.
struct Making
  args: String[]
  lib: Bool
  # With `--native`, the processor of this machine, or "" when nothing says it.
  processor: String
end

# Where the object of this text is kept, or "".
def _kept_object(h: Host, kind: String, text: String, how: Making) -> String
  of_machine = how.args.includes?("-march=native")
  return "" if of_machine and how.processor.empty?

  about = [kind, "library #{how.lib}", how.args.join(" "), text]
  about.push(how.processor) if of_machine
  kept = kept_path(h, about)
  return "" if kept.empty?

  kept + ".o"
end

# Writes the units of a program for clang, one after the other, and gives what
# keeps each object.
def _write_units(h: Host, c: Cut, how: Making) -> String[]
  let all: String[] = []
  for i in 0...unit_count(c)
    arena
      text = unit_text(c, i)
      kept = _kept_object(h, "ll", text, how)
      all.push_copy(kept)
      write_file("#{h.folder}/unit#{i}.ll", text) unless kept_file?(h, kept)
    end
  end
  all
end

# What is left to do for an executable or a library, once its files are written.
struct Plan
  # Where it will be: where it was wanted, or a place in the cache if the same one
  # was made before. There is nothing to do then.
  out: String
  done: Bool
  # The line of clang for each object that is not kept, the object, and where to
  # keep it.
  commands: String[]
  made: String[]
  kept: String[]
  # The line that links them all, and where to keep the whole.
  link: String
  whole: String
  # What a debugger needs goes beside it.
  apart: Bool
end

# Makes an executable or a library, and gives its path. `path` is the one of the
# program.
def compile(h: Host, m: Module, src: Sources, path: String, out: String, opts: Wanted) -> String
  compile_all(h, [plan(h, m, src, path, out, opts)])[0]
end

# Makes all of these, with clang on every processor.
def compile_all(h: Host, plans: Plan[]) -> String[]
  let commands: String[] = []
  let links: String[] = []
  for p in plans
    next if p.done

    p.commands.each { |c| commands.push(c) }
    links.push(p.link)
  end
  clang_lines(h, commands)
  for p in plans
    for i in 0...p.made.length
      keep_file(h, p.made[i], p.kept[i])
    end
  end
  clang_lines(h, links)
  for p in plans
    next if p.done

    if p.apart
      # The linker leaves the lines in the objects, which are about to go.
      throw "dsymutil failed" if System.status(["dsymutil", p.out]) != 0
    end
    unless p.whole.empty?
      keep_file(h, p.out, p.whole)
      clean_cache(h)
    end
  end
  plans.map { |p| p.out }
end

# Writes the files of a program for clang, in the folder of the build.
def plan(h: Host, m: Module, src: Sources, path: String, out: String, opts: Wanted) -> Plan
  name = module_name(path)
  own = ["-O0"]
  own = _words(_FAST) if opts.fast
  own.push("-march=native") if opts.native
  processor = ""
  processor = _processor() if opts.native
  of_program = Making.new(own, opts.lib, processor)
  of_runtime = Making.new(_words("#{_FAST} #{_SECTIONS}"), opts.lib, "")
  native = runtime_texts(opts.own, ["native.c"])[0]
  files = [ForClang.new("native.c", of_runtime.args, _kept_object(h, ".c", native, of_runtime))]
  write_file(h.folder + "/native.c", native)
  if opts.lib
    all = exports(m)
    wrappers(m, src, all, name).each_with_index do |text, i|
      files.push(ForClang.new("library#{i}.c", own, _kept_object(h, ".c", text, of_program)))
      write_file("#{h.folder}/library#{i}.c", text)
    end
    beside = folder(out) + name
    write_file(beside + ".h", c_header(m, all, name))
    write_file(beside + ".json", manifest(m, src, all, name))
  end
  how = Options.new(
    overflow: opts.overflow,
    debug: opts.debug,
    fast: opts.fast,
    wasm: false,
    threads: false,
    arm: arm?(h)
  )
  _write_units(h, units(m, src, how), of_program).each_with_index do |kept, i|
    files.push(ForClang.new("unit#{i}.ll", own, kept))
  end

  let link: String[] = []
  if opts.lib
    link.push("-shared")
    # Without it, a C program would look for the library where it was built.
    link.push("-Wl,-install_name,@rpath/#{file_name(out)}") if mac?(h)
  end
  dead = "-Wl,--gc-sections"
  dead = "-Wl,-dead_strip" if mac?(h)
  link.push(dead)
  link.push("-ldl") if not mac?(h) and not card_loops(m).empty?  # apart until glibc 2.34

  # On a Mac, what a debugger needs is not in the file: it is made beside it.
  apart = opts.debug and mac?(h)
  whole = ""
  if not apart and files.all? { |f| f.kept != "" }
    whole = kept_path(h, files.map { |f| f.kept } + link)
    return Plan.new(whole, true, [], [], [], "", "", false) if kept_file?(h, whole)
  end

  _write_runtime(h, opts.own, _words(_SHARED))
  let commands: String[] = []
  let objects: String[] = []
  let made: String[] = []
  let kept: String[] = []
  for f in files
    if kept_file?(h, f.kept)
      objects.push(f.kept)
      next
    end
    object = "#{h.folder}/#{stem(f.file)}.o"
    words = f.args + ["-Wno-override-module", "-c"]
    words = words + ["-DZS_LIB", "-fPIC", "-fvisibility=hidden"] if opts.lib
    commands.push(clang_line(words + ["#{h.folder}/#{f.file}", "-o", object]))
    objects.push(object)
    made.push(object)
    kept.push(f.kept)
  end
  # A program of half a million lines has too many objects for a line.
  words = h.folder + "/words"
  write_file(words, clang_line(objects + link + ["-o", out, "-lm", "-lpthread"]))
  Plan.new(out, false, commands, made, kept, clang_line(["@" + words]), whole, apart)
end

# Makes an executable or a library at `out`.
def compile_to(h: Host, m: Module, src: Sources, path: String, out: String, opts: Wanted)
  made = compile(h, m, src, path, out, opts)
  return if made == out

  part = out
  # A program that uses the old one keeps it: the new file takes its name.
  plain = not File.exists(out) or File.is_file(out)
  part = "#{folder(out)}.#{file_name(out)}.#{any_name()}.tmp" if plain
  try
    File.copy(made, part)
    File.rename(part, out) if plain
  catch e
    forget_file(part) if plain
    throw "cannot write #{out}: #{io_error(e)}"
  end
end

# ---- WebAssembly ------------------------------------------------------------

# `NAME.js` and `NAME.wasm`: a module of JavaScript and what it loads.
def compile_wasm(h: Host, m: Module, src: Sources, out: String, opts: Wanted)
  if File.is_file(out) and not File.read(out).starts_with?("// Generated by zeus")
    throw "#{out} exists and is not from zeus: choose another name with `-o`"
  end
  at = uses_system(m)
  if at >= 0
    p = place(src, at)
    why = "WebAssembly has no files, no input, no environment and no arguments. Let JavaScript"
    throw "#{src.files[p.file].path}:#{p.line}:#{p.column}: #{why} give what the program needs to one of its functions"
  end
  threads = uses_threads?(m)
  how = Options.new(
    overflow: opts.overflow,
    # The lines are for the debuggers of a system.
    debug: false,
    fast: opts.fast,
    wasm: true,
    threads: threads,
    arm: false
  )
  program = generate(m, src, how) + page_bridge(m, threads)
  more = runtime_texts(opts.own, _words(_OF_WASM)) + _wasm_words(threads)
  kept = kept_path(h, more + ["program", program, "fast #{opts.fast}"])
  object = kept
  unless kept_file?(h, kept)
    object = _wasm_object(h, program, more, threads, opts)
    keep_file(h, object, kept)
    clean_cache(h)
  end
  let linked: Linked? = nil
  try
    linked = link(File.read(object), opts.debug, threads)
  catch e
    throw "cannot make a module of what clang wrote. This is a bug in Zeus.\n#{e}"
  end
  return if linked == nil

  js = page_module(m, src, stem(out), linked, File.read(opts.own + "/runtime/wasm.js"))
  beside = folder(out) + stem(out) + ".wasm"
  try
    File.write(beside, linked.module_)
  catch e
    throw "cannot write #{beside}: #{io_error(e)}"
  end
  write_file(out, js)
end

# The program with what it uses of the runtime, in one object.
def _wasm_object(h: Host, program: String, more: String[], threads: Bool, opts: Wanted) -> String
  target = _wasm_words(threads)
  at = h.folder + "/"
  runtime = kept_path(h, more + ["runtime"])
  unless kept_file?(h, runtime)
    _write_runtime(h, opts.own, _words("#{_SHARED} #{_OF_WASM}"))
    args = ["-O2", "-ffreestanding", "-emit-llvm", "-c", at + "wasm.c", "-o", at + "wasm.bc"]
    clangs(h, [target + args])
    keep_file(h, at + "wasm.bc", runtime)
    runtime = at + "wasm.bc"
  end
  write_file(at + "program.ll", program)
  plain = ["-emit-llvm", "-O0", "-Wno-override-module", "-c", at + "program.ll", "-o", at + "program.bc"]
  clangs(h, [target + plain])
  # clang links nothing for WebAssembly, but adds bitcode to the C that it
  # compiles, here none. Only what the program uses of the runtime goes in, and is
  # optimised with it.
  write_file(at + "all.c", "")
  level = "-O0"
  level = "-O2" if opts.fast
  join = [level, "-S", "-emit-llvm", "-Xclang", "-mlink-bitcode-file", "-Xclang", at + "program.bc"]
  join = join + ["-Xclang", "-mlink-builtin-bitcode", "-Xclang", runtime, "-c", at + "all.c", "-o", at + "all.ll"]
  clangs(h, [target + join])
  write_file(at + "last.ll", quick_products(File.read(at + "all.ll")))
  clangs(h, [target + [level, "-Wno-override-module", "-c", at + "last.ll", "-o", at + "program.o"]])
  at + "program.o"
end
