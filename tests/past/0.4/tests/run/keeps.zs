# Functions and methods that fill the arrays they are given.
struct Token
  kind: String
  text: String
end

struct Lexer
  text: String
  pos: Int
  tokens: Token[]

  def _digit? -> Bool
    c = @text.byte(@pos)
    c >= 48 && c <= 57
  end

  def take(kind: String, start: Int)
    @tokens.push(Token.new("#{kind}#{@tokens.length}", @text.byteslice(start, @pos - start)))
  end

  def number
    start = @pos
    while @pos < @text.bytesize && @_digit?
      @pos += 1
    end
    @take("n", start)
  end

  def run
    while @pos < @text.bytesize
      if @_digit?
        @number
      else
        @pos += 1
        @take("op", @pos - 1)
      end
    end
  end
end

def fill(names: String[], n: Int)
  for i in 0...n
    names.push("n#{i}")
  end
end

def twice(rows: String[][])
  let row: String[] = []
  fill(row, 2)
  rows.push(row)
  fill(rows[0], 1)
end

def group(words: String[], by: Hash<Int, String[]>)
  for w in words
    row = by.get(w.length) ?? []
    row.push("<#{w}>")
    by[w.length] = row
  end
end

lexer = Lexer.new("12+345*6", 0, [])
lexer.run
for t in lexer.tokens
  print(t.kind, t.text)
end

# Everything made in an arena can meet there.
arena
  inside = Lexer.new("7-#{lexer.pos}", 0, [])
  inside.run
  print(inside.tokens.length, inside.tokens[2].text)
end

let rows: String[][] = []
twice(rows)
twice(rows)
print(rows[0].length, rows[1].length, rows[0][3])

let by: Hash<Int, String[]> = {}
group(["a", "bb", "c", "dd", "e"], by)
print(by[1].length, by[2][1])
