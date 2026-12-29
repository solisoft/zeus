# A small language model, a transformer: it reads characters one by one, and
# after each one gives the chances of the next. `train.zs` finds its weights,
# and `write.zs` lets it write.

# The numbers that stand for one character inside the model, in how many parts
# its attention looks at them, how many layers there are, and how many
# characters it can see at once.
const WIDTH = 192
const HEADS = 6
const PART = WIDTH / HEADS
const INNER = WIDTH * 4
const LAYERS = 4
const SEEN = 256
const LETTERS = 128

# The weights, as tables with one row after the other: what a character is, what
# its place is, six tables for each layer, and the way back to characters.
struct Model
  tables: Float32[][]

  def letters -> Float32[]
    @tables[0]
  end

  def places -> Float32[]
    @tables[1]
  end

  # 0, 1 and 2 ask, answer and carry; 3 puts the heads together; 4 and 5 think.
  def of(layer: Int, which: Int) -> Float32[]
    @tables[2 + layer * 6 + which]
  end

  def out -> Float32[]
    @tables[2 + LAYERS * 6]
  end
end

# The rows and the columns of each table.
def sizes -> Int[][]
  out = [[LETTERS, WIDTH], [SEEN, WIDTH]]
  for layer in 0...LAYERS
    for square in 0...4
      out.push([WIDTH, WIDTH])
    end
    out.push([WIDTH, INNER])
    out.push([INNER, WIDTH])
  end
  out.push([WIDTH, LETTERS])
  out
end

# The bytes of a text, with a space for each one that the model does not know.
def letters_of(text: String) -> Byte[]
  text.bytes.map { |b| known(b) }
end

def known(b: Byte) -> Byte
  return 32.to_byte if b > 126
  b
end

def save(model: Model, path: String)
  File.write(path, "")
  for table in model.tables
    File.append(path, table.to_bytes)
  end
end

def open_model(path: String) -> Model
  bytes = File.read(path).bytes
  let tables: Float32[][] = []
  at = 0
  for size in sizes()
    last = at + size[0] * size[1] * 4
    tables.push(Float32.from_bytes(bytes.slice(at, last)))
    at = last
  end
  assert(at == bytes.length)
  Model.new(tables: tables)
end
