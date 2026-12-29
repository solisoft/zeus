# A function can keep something new in an array it is given. Each call is
# checked: the array must end with the arena of the call.
struct Lexer
  text: String
  tokens: String[]

  def run
    @tokens.push(@text.byteslice(0, 1))
  end

  def deep
    arena
      @run  #! E0302
    end
  end
end

def fill(names: String[], n: Int)
  names.push("n#{n}")
end

def through(names: String[])
  fill(names, 1)
  fill(names, 2)
end

def last_of(n: Int, names: String[])
  fill(names, n) if n == 0
  last_of(n - 1, names) if n > 0
end

def push<T>(all: T[], x: T)
  all.push(x)
end

def nest(all: String[][], row: String[])
  arena
    all.push(row)  #! E0302
  end
end

def from_block(all: String[][], f: Fn() -> String[])
  all.push(f())
end

def first(h: Hash<Int, String[]>, names: String[])
  h[1] = names
end

let all: String[] = []
let rows: String[][] = []
let h: Hash<Int, String[]> = {}
lexer = Lexer.new("a b", all)
through(all)
last_of(3, all)
lexer.run
push(all, "x")
push(rows, all)
nest(rows, all)
from_block(rows) { ["a#{1}"] }
first(h, all)
arena
  through(all)  #! E0302
  last_of(3, all)  #! E0302
  lexer.run  #! E0302
  push(all, "y")  #! E0302
  push([1], 2)
  from_block(rows) { ["a#{1}"] }  #! E0302
  first(h, all)  #! E0302
  let mine: String[] = []
  through(mine)
  other = Lexer.new("c d", mine)
  other.run
  mixed = Lexer.new("c#{1}", all)
  mixed.run  #! E0302
end
parallel for i in 0...2
  fill(all, i)  #! E0302
end
