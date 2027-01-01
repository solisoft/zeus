# The compiler of Zeus, written in Zeus. For now it lays out programs, checks them,
# and writes what LLVM gets:
#
#   zeus build compiler/main.zs -o zeus-in-zeus
#   ./zeus-in-zeus fmt FILE.zs... [--check]
#   ./zeus-in-zeus check FILE.zs [--json]
#
# `check` reads the files that come with the compiler, such as `prelude.zs`, from
# the folder that `ZEUS_OWN` names, or from `src`.
#
# And it shows how it reads programs, and what it makes of them, for the tests:
#
#   ./zeus-in-zeus tree FILE.zs...
#   ./zeus-in-zeus typed FOLDER FILE.zs...
#   ./zeus-in-zeus ir FOLDER HOW FILE.zs...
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

# A program and its tests, once checked.
struct Front
  src: Sources
  m: Module
  diags: Diag[]
end

def front(file: String, own: String) -> Front
  l = load(file, own)
  return Front.new(l.src, new_module(), l.diags) unless l.diags.empty?

  for t in l.prog.tests
    l.prog.fns.push(t.run)
  end
  done = check(l.src, l.tree, l.prog)
  Front.new(l.src, done.m, done.diags)
end

# What a program is once checked, or its mistakes.
def show_typed(file: String, own: String) -> String
  f = front(file, own)
  return show_module(f.m) if f.diags.empty?

  f.diags.map { |d| show_diag(d) }.join("")
end

# The LLVM IR of a program, or its mistakes. `how` has the names of what to turn
# on: `fast,wasm,threads,debug,wrap,units,aarch64`.
def show_ir(file: String, own: String, how: String[]) -> String
  f = front(file, own)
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

def check_file(file: String, json: Bool) -> Int
  let all: Front? = nil
  try
    all = front(file, getenv("ZEUS_OWN") ?? "src")
  catch e
    System.warn("zeus: cannot read #{file}: #{e}")
    return 1
  end
  return 1 if all == nil

  if json
    print(to_json(all.src, all.diags))
  elsif not all.diags.empty?
    report(all.src, all.diags)
  end
  return 0 if all.diags.empty?

  1
end

def run(args: String[]) -> Int
  files = args.drop([args.length, 1].min).filter { |a| a != "--check" and a != "--json" }
  return fmt(files, args.includes?("--check")) if not files.empty? and args[0] == "fmt"

  return check_file(files[0], args.includes?("--json")) if files.length == 1 and args[0] == "check"

  if not files.empty? and args[0] == "tree"
    for file in files
      arena
        print(show(File.read(file)) + "== next")
      end
    end
    return 0
  end
  if files.length > 1 and args[0] == "typed"
    for file in files.slice(1)
      arena
        print(show_typed(file, files[0]) + "== next")
      end
    end
    return 0
  end
  if files.length > 2 and args[0] == "ir"
    for file in files.slice(2)
      arena
        print(show_ir(file, files[0], files[1].split(",")) + "== next")
      end
    end
    return 0
  end
  System.warn("zeus: write `fmt FILE.zs... [--check]` or `check FILE.zs [--json]`")
  1
end

exit(run(System.argv))
