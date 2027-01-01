# The compiler of Zeus, written in Zeus. For now it lays out programs:
#
#   zeus build compiler/main.zs -o zeus-in-zeus
#   ./zeus-in-zeus fmt FILE.zs... [--check]
#
# And it shows how it reads them, for the tests:
#
#   ./zeus-in-zeus tree FILE.zs...
import "./diag.zs"
import "./lexer.zs"
import "./layout.zs"
import "./tree.zs"
import "./parser.zs"
import "./sources.zs"
import "./show.zs"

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

def run(args: String[]) -> Int
  files = args.drop([args.length, 1].min).filter { |a| a != "--check" }
  return fmt(files, args.includes?("--check")) if not files.empty? and args[0] == "fmt"

  if not files.empty? and args[0] == "tree"
    for file in files
      arena
        print(show(File.read(file)) + "== next")
      end
    end
    return 0
  end
  System.warn("zeus: write `fmt FILE.zs... [--check]`")
  1
end

exit(run(System.argv))
