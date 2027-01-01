# The compiler of Zeus, written in Zeus. For now it lays out programs:
#
#   zeus build compiler/main.zs -o zeus-in-zeus
#   ./zeus-in-zeus fmt FILE.zs... [--check]
import "./diag.zs"
import "./lexer.zs"
import "./layout.zs"

def main(args: String[]) -> Int
  files = args.drop(1).filter { |a| a != "--check" }
  if args.empty? or args[0] != "fmt" or files.empty?
    System.warn("zeus: write `fmt FILE.zs... [--check]`")
    return 1
  end
  check = args.includes?("--check")
  code = 0
  for file in files
    arena
      src = File.read(file)
      l = lexer(src, 0, src.bytesize, false, false)
      try
        lex(l)
      catch e
        throw e if l.diags.empty?

        System.warn("#{file}: #{l.diags[0].message}")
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

exit(main(System.argv))
