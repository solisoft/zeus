# From a checked module to a file on disk: writes the IR and the C around it, and
# hands both to clang.
import "./ir.zs"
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

# A file for clang, and the object it becomes.
struct ForClang
  file: String
  text: String
  args: String[]
  # Where the object is kept, or "".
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

# Makes an executable or a library, and gives its path: `out`, or a place in the
# cache if the same one was made before. `path` is the one of the program.
def compile(h: Host, m: Module, src: Sources, path: String, out: String, opts: Wanted) -> String
  name = module_name(path)
  own = ["-O0"]
  own = _words(_FAST) if opts.fast
  own.push("-march=native") if opts.native
  files = [ForClang.new("native.c", runtime_texts(opts.own, ["native.c"])[0], _words("#{_FAST} #{_SECTIONS}"), "")]
  if opts.lib
    all = exports(m)
    wrappers(m, src, all, name).each_with_index do |text, i|
      files.push(ForClang.new("library#{i}.c", text, own, ""))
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
  units(m, src, how).each_with_index do |text, i|
    files.push(ForClang.new("unit#{i}.ll", text, own, ""))
  end
  processor = ""
  processor = _processor() if opts.native
  for i in 0...files.length
    f = files[i]
    of_machine = f.args.includes?("-march=native")
    next if of_machine and processor.empty?

    kind = f.file.byteslice(f.file.bytesize - 2, 2)
    about = [kind, "library #{opts.lib}", f.args.join(" "), f.text]
    about.push(processor) if of_machine
    kept = kept_path(h, about)
    files[i].kept = kept + ".o" unless kept.empty?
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

  # On a Mac, what a debugger needs is not in the file: it is made beside it.
  apart = opts.debug and mac?(h)
  whole = ""
  if not apart and files.all? { |f| f.kept != "" }
    whole = kept_path(h, files.map { |f| f.kept } + link)
    return whole if kept_file?(h, whole)
  end

  _write_runtime(h, opts.own, _words(_SHARED))
  let commands: String[][] = []
  let objects: String[] = []
  let made: Int[] = []
  for i in 0...files.length
    f = files[i]
    if kept_file?(h, f.kept)
      objects.push(f.kept)
      next
    end
    made.push(i)
    file = "#{h.folder}/#{f.file}"
    object = file.byteslice(0, file.bytesize - f.file.bytesize) + stem(f.file) + ".o"
    write_file(file, f.text)
    words = f.args + ["-Wno-override-module", "-c"]
    words = words + ["-DZS_LIB", "-fPIC", "-fvisibility=hidden"] if opts.lib
    commands.push(words + [file, "-o", object])
    objects.push(object)
  end
  clangs(h, commands)
  for i in made
    keep_file(h, objects[i], files[i].kept)
  end
  clangs(h, [objects + link + ["-o", out, "-lm", "-lpthread"]])
  if apart
    # The linker leaves the lines in the objects, which are about to go.
    throw "dsymutil failed" if System.status(["dsymutil", out]) != 0
  end
  unless whole.empty?
    keep_file(h, out, whole)
    clean_cache(h)
  end
  out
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
