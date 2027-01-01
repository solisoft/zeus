# The compiler of Zeus, written in Zeus. It can compile itself:
#
#   zeus build compiler/main.zs -o zeus-in-zeus
#   ./zeus-in-zeus build compiler/main.zs -o zeus-in-zeus
#
# The files that come with the compiler, such as `prelude.zs` and the runtime, are
# in the folder that `ZEUS_OWN` names, or in `src`.
#
# And it shows how it reads programs, and what it makes of them, for the tests:
#
#   ./zeus-in-zeus tree FILE.zs...
#   ./zeus-in-zeus typed FOLDER FILE.zs...
#   ./zeus-in-zeus ir FOLDER HOW FILE.zs...
#   ./zeus-in-zeus around FOLDER FILE.zs...
import "./diag.zs"
import "./lexer.zs"
import "./layout.zs"
import "./tree.zs"
import "./parser.zs"
import "./sources.zs"
import "./show.zs"
import "./ir.zs"
import "./check.zs"
import "./show_typed.zs"
import "./gen.zs"
import "./units.zs"
import "./debug.zs"
import "./writes.zs"
import "./c_side.zs"
import "./page.zs"
import "./host.zs"
import "./build.zs"

# Writes the mistakes on the error output, for a person.
def report(s: Sources, diags: Diag[])
  System.warn(render_all(s, diags, false))
  many = "s"
  many = "" if diags.length == 1
  System.warn("#{diags.length} error#{many}")
end

# Lays out each file, or names the ones that are not.
def fmt(files: String[], check: Bool) -> Int
  code = 0
  for file in files
    arena
      s = no_sources()
      try
        s = add_source(s, file, read_source(file), false)
      catch e
        System.warn("zeus: cannot read #{file}: #{e}")
        return 1
      end
      src = source_text(s, 0)
      l = lexer(src, 0, src.bytesize, false, false)
      try
        lex(l)
        # Only a program that can be read has a layout.
        parse(parser(src, l.out.slice(0), l.parts, new_tree(), l.diags, false))
      catch e
        throw e if e != STOP

        report(s, [l.diags[0]])
        code = 1
        next
      end
      new = layout(src, l.out)
      if new == nil
        System.warn("zeus: cannot lay out #{file}. This is a bug in Zeus.")
        return 1
      end
      if new != src
        print(file)
        if check
          code = 1
        else
          File.write(file, new)
        end
      end
    end
  end
  code
end

# The program with its layout, or its first mistake, then what can be read of it
# and all the mistakes, in the two ways to mend a text.
def show(src: String) -> String
  tree = new_tree()
  s = Shower.new(tree, ["strict\n"])
  l = lexer(src, 0, src.bytesize, false, false)
  try
    lex(l)
    show_program(s, parse(parser(src, l.out.slice(0), l.parts, tree, l.diags, false)))
    s.out.push(layout(src, l.out) ?? "no layout\n")
  catch e
    throw e if e != STOP

    s.out.push(show_diag(l.diags[0]))
  end
  for short in [false, true]
    s.out.push("mend #{short}\n")
    l = lexer(src, 0, src.bytesize, true, short)
    lex(l)
    p = parser(src, l.out, l.parts, tree, [], true)
    show_program(s, parse(p))
    for d in l.diags
      s.out.push(show_diag(d))
    end
    for i in 0...[p.diags.length, p.s[LAST]].min
      s.out.push(show_diag(p.diags[i]))
    end
  end
  s.out.join("")
end

# A program once checked, with its tests if they are wanted.
struct Front
  src: Sources
  m: Module
  diags: Diag[]
end

def front(file: String, own: String, tested: Bool) -> Front
  l = load(file, own)
  return Front.new(l.src, new_module(), l.diags) unless l.diags.empty?

  if tested
    for t in l.prog.tests
      l.prog.fns.push(t.run)
    end
  end
  done = check(l.src, l.tree, l.prog)
  Front.new(l.src, done.m, done.diags)
end

# What a program is once checked, or its mistakes.
def show_typed(file: String, own: String) -> String
  f = front(file, own, true)
  return show_module(f.m) if f.diags.empty?

  f.diags.map { |d| show_diag(d) }.join("")
end

# The LLVM IR of a program, or its mistakes. `how` has the names of what to turn
# on: `fast,wasm,threads,debug,wrap,units,aarch64`.
def show_ir(file: String, own: String, how: String[]) -> String
  f = front(file, own, true)
  return f.diags.map { |d| show_diag(d) }.join("") unless f.diags.empty?

  # There is no code for it yet.
  wasm = how.includes?("wasm")
  threads = how.includes?("threads")
  return "the graphics card\n" if (threads or not wasm) and f.m.loops.any? { |p| p.card }

  opts = Options.new(
    overflow: not how.includes?("wrap"),
    debug: how.includes?("debug"),
    fast: how.includes?("fast"),
    wasm: wasm,
    threads: threads,
    arm: how.includes?("aarch64")
  )
  return units(f.m, f.src, opts).join("== unit\n") if how.includes?("units")

  generate(f.m, f.src, opts)
end

# The C and the JavaScript around a library, or the mistakes of a program.
def show_around(file: String, own: String) -> String
  f = front(file, own, true)
  return f.diags.map { |d| show_diag(d) }.join("") unless f.diags.empty?
  return "the graphics card\n" if f.m.loops.any? { |p| p.card }

  name = module_name(file)
  all = exports(f.m)
  out = [c_header(f.m, all, name), manifest(f.m, f.src, all, name)] + wrappers(f.m, f.src, all, name)
  out.push(page_bridge(f.m, uses_threads?(f.m)))
  out.push("system #{uses_system(f.m)}\n")
  out.join("== part\n")
end

# ---- the commands -----------------------------------------------------------

const _USAGE = "zeus — a compiled sibling of Soli for low-level work

  zeus run FILE.zs [ARGUMENTS]     compile and run
  zeus build FILE.zs [-o OUT]      compile to an executable
  zeus build FILE.zs --lib         compile to a shared library, with its C
                                   header and a JSON manifest beside it
  zeus build FILE.zs --wasm        compile to WebAssembly, with a JavaScript
                                   module beside it that loads it
  zeus check FILE.zs [--json]      report errors, without compiling
  zeus fmt FILE.zs... [--check]    put spaces, indentation and empty lines in
                                   order, or only name the files to change

Options of run and build:
  --wrap       integer overflow wraps instead of stopping the program
  --native     use every instruction of this processor (not portable)
  -g           keep the lines and the variables for a debugger or a profiler
  -O0          do not optimise: every variable can be read, and it runs slowly
  --emit-ir    print the LLVM IR and stop
"

# What the words of a command ask for.
struct Command
  # Those that are no option: `build`, then the file.
  words: String[]
  # The options that were there.
  on: String[]
  out: String?
  # What `zeus run` gives to the program.
  given: String[]
end

const _OF_RUN = "--wrap --native -g -O0 --emit-ir"
const _SWITCHES = "--json --lib --wasm --check --help -h --version"

# Windows also writes a path with `\`, and everything here cuts it at `/`.
def _path(word: String) -> String
  return word if getenv("OS") != "Windows_NT"

  word.split("\\").join("/")
end

def command_of(args: String[]) -> Command
  let words: String[] = []
  let on: String[] = []
  let out: String? = nil
  of_run = _OF_RUN.split(" ")
  switches = _SWITCHES.split(" ")
  i = 0
  while i < args.length
    a = args[i]
    i += 1
    if words.length == 2 and words[0] == "run" and not of_run.includes?(a)
      # What follows the file is for the program, from the first word that is not
      # an option of `zeus`. After `--`, everything is.
      i -= 1 if a != "--"
      return Command.new(words, on, out, args.slice(i))
    end
    if a == "-o"
      throw "`-o` needs a file name" if i >= args.length

      out = _path(args[i])
      i += 1
    elsif of_run.includes?(a) or switches.includes?(a)
      on.push(a)
    elsif a.starts_with?("-")
      throw "unknown option `#{a}`\n\n#{_USAGE}"
    else
      words.push(_path(a))
    end
  end
  Command.new(words, on, out, [])
end

def _own -> String
  getenv("ZEUS_OWN") ?? "src"
end

def _front_of(file: String, tested: Bool) -> Front
  try
    return front(file, _own(), tested)
  catch e
    throw "cannot read #{file}: #{e}"
  end
end

def _check(file: String, json: Bool) -> Int
  all = _front_of(file, true)
  if json
    print(to_json(all.src, all.diags))
  elsif not all.diags.empty?
    report(all.src, all.diags)
  end
  return 0 if all.diags.empty?

  1
end

# `zeus run` and `zeus build`.
def _compile(c: Command) -> Int
  file = c.words[1]
  wasm = c.on.includes?("--wasm")
  lib = c.on.includes?("--lib")
  if wasm and (c.words[0] == "run" or lib or c.on.includes?("--native"))
    throw "`--wasm` is an option of `zeus build`, without `--lib` or `--native`"
  end
  f = _front_of(file, false)
  unless f.diags.empty?
    report(f.src, f.diags)
    return 1
  end
  throw "the compiler in Zeus has no code for the graphics card yet" if f.m.loops.any? { |p| p.card }

  opts = Wanted.new(
    own: _own(),
    overflow: not c.on.includes?("--wrap"),
    native: c.on.includes?("--native"),
    lib: lib and c.words[0] == "build",
    debug: c.on.includes?("-g"),
    fast: not c.on.includes?("-O0")
  )
  h = host_for(opts.own)
  try
    return _compile_on(h, c, f, opts, wasm)
  finally
    end_host(h)
  end
end

def _compile_on(h: Host, c: Command, f: Front, opts: Wanted, wasm: Bool) -> Int
  file = c.words[1]
  if c.on.includes?("--emit-ir")
    how = Options.new(
      overflow: opts.overflow,
      debug: opts.debug,
      fast: opts.fast,
      wasm: wasm,
      threads: wasm and uses_threads?(f.m),
      arm: arm?(h)
    )
    for line in generate(f.m, f.src, how).delete_suffix("\n").split("\n")
      print(line)
    end
    return 0
  end
  if c.words[0] == "run"
    return System.status([compile(h, f.m, f.src, file, h.folder + "/program", opts)] + c.given)
  end

  beside = folder(file)
  out = beside + stem(file)
  out += ".js" if wasm
  if opts.lib
    out = "#{beside}lib#{module_name(file)}.so"
    out = "#{beside}lib#{module_name(file)}.dylib" if mac?(h)
  end
  out = c.out ?? out
  if wasm
    compile_wasm(h, f.m, f.src, out, opts)
  else
    compile_to(h, f.m, f.src, file, out, opts)
  end
  print(out)
  0
end

# Shows each of these programs, for the tests.
def _show_all(files: String[], show_one: Fn(String) -> String) -> Int
  for file in files
    arena
      print(show_one(file) + "== next")
    end
  end
  0
end

def run(args: String[]) -> Int
  c = command_of(args)
  w = c.words
  if w.empty? or c.on.includes?("--help") or c.on.includes?("-h") or w[0] == "help"
    if c.on.includes?("--version")
      print("zeus #{VERSION}")
    else
      print(_USAGE.delete_suffix("\n"))
    end
    return 0
  end
  out = c.out
  throw "`#{out}` is a folder: `-o` needs the name of a file" if out != nil and File.is_dir(out)

  files = w.slice(1)
  case w[0]
  when "tree" then return _show_all(files, fn(f) show(File.read(f)))
  when "typed" then return _show_all(files.slice(1), fn(f) show_typed(f, files[0]))
  when "around" then return _show_all(files.slice(1), fn(f) show_around(f, files[0]))
  when "ir" then return _show_all(files.slice(2), fn(f) show_ir(f, files[0], files[1].split(",")))
  end
  known = ["run", "build", "check", "fmt"].includes?(w[0])
  throw "unknown command `#{w[0]}`\n\n#{_USAGE}" unless known
  throw "`zeus #{w[0]}` needs a file" if files.empty?
  return fmt(files, c.on.includes?("--check")) if w[0] == "fmt"
  throw "wrong number of arguments for `zeus #{w[0]}`\n\n#{_USAGE}" if files.length > 1
  return _check(files[0], c.on.includes?("--json")) if w[0] == "check"

  _compile(c)
end

def _start -> Int
  try
    return run(System.argv)
  catch e
    System.warn("zeus: #{e}")
  end
  1
end

exit(_start())
