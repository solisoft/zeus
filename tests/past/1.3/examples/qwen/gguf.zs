# Reads a GGUF file, the format in which open models are shared: first what the
# model is, as names with a value, then its tables of numbers.

struct Table
  sizes: Int[]
  kind: Int
  at: Int

  def count -> Int
    n = 1
    for size in @sizes
      n *= size
    end
    n
  end
end

struct Gguf
  path: String
  numbers: Hash<String, Float>
  texts: Hash<String, String>
  lists: Hash<String, String[]>
  rows: Hash<String, Float[]>
  tables: Hash<String, Table>
  # Where the numbers of the tables start.
  start: Int

  def number(name: String) -> Float
    @numbers.get(name) ?? _missing(name)
  end

  def int(name: String) -> Int
    @number(name).to_i
  end

  def table(name: String) -> Table
    found = @tables.get(name)
    throw "the model has no table `#{name}`" if found.nil?

    found
  end

  # A table that has its numbers as `Float32`.
  def floats(name: String) -> Float32[]
    t = @table(name)
    assert(t.kind == 0, "#{name} is not a table of Float32")
    Float32.from_bytes(@bytes(t, t.count * 4))
  end

  # The numbers of a table as they are in the file.
  def bytes(t: Table, count: Int) -> Byte[]
    part = File.read_part(@path, @start + t.at, count)
    throw "#{@path} ends too early" if part.bytesize < count

    part.bytes
  end
end

def _missing(name: String) -> Float
  throw "the model does not say `#{name}`"
end

# Goes through the start of the file, of which it has a part.
struct Reader
  path: String
  part: String
  from: Int
  at: Int

  # The next bytes, that are at `@at - count` then.
  def take(count: Int)
    if @at + count > @part.bytesize
      @from += @at
      @at = 0
      @part = File.read_part(@path, @from, [count, 1 << 20].max)
      throw "#{@path} ends too early" if @part.bytesize < count
    end
    @at += count
  end

  def whole(bytes: Int) -> Int
    @take(bytes)
    n = 0
    for i in 0...bytes
      n = n | @part.byte(@at - bytes + i) << (8 * i)
    end
    n
  end

  def text -> String
    count = @whole(8)
    @take(count)
    @part.byteslice(@at - count, count)
  end

  # A number of one of the types that the format counts from 0 to 12.
  def number(kind: Int) -> Float
    match kind
      0 => @whole(1).to_f,
      7 => @whole(1).to_f,
      1 => (@whole(1) << 56 >> 56).to_f,
      2 => @whole(2).to_f,
      3 => (@whole(2) << 48 >> 48).to_f,
      4 => @whole(4).to_f,
      5 => (@whole(4) << 32 >> 32).to_f,
      6 => Float32.from_bytes(@_part(4))[0].to_f,
      10 => @whole(8).to_f,
      11 => @whole(8).to_f,
      12 => Float.from_bytes(@_part(8))[0],
      _ => throw "a number of the unknown type #{kind}",
    end
  end

  def _part(count: Int) -> Byte[]
    @take(count)
    @part.byteslice(@at - count, count).bytes
  end
end

def open_gguf(path: String) -> Gguf
  r = Reader.new(path: path, part: "", from: 0, at: 0)
  r.take(4)
  throw "#{path} is not a GGUF file" if r.part.byteslice(0, 4) != "GGUF"

  version = r.whole(4)
  throw "version #{version} of GGUF is not known here" if version < 2 or version > 3

  let tables: Hash<String, Table> = {}
  let numbers: Hash<String, Float> = {}
  let texts: Hash<String, String> = {}
  let lists: Hash<String, String[]> = {}
  let rows: Hash<String, Float[]> = {}
  count = r.whole(8)
  keys = r.whole(8)
  for k in 0...keys
    name = r.text
    kind = r.whole(4)
    if kind == 8
      texts[name] = r.text
    elsif kind == 9
      inside = r.whole(4)
      size = r.whole(8)
      let list: String[] = []
      let row: Float[] = []
      for i in 0...size
        if inside == 8
          list.push(r.text)
        else
          row.push(r.number(inside))
        end
      end
      lists[name] = list
      rows[name] = row
    else
      numbers[name] = r.number(kind)
    end
  end
  for t in 0...count
    name = r.text
    let sizes: Int[] = []
    for i in 0...r.whole(4)
      sizes.push(r.whole(8))
    end
    kind = r.whole(4)
    tables[name] = Table.new(sizes: sizes, kind: kind, at: r.whole(8))
  end
  line = (numbers.get("general.alignment") ?? 32.0).to_i
  Gguf.new(
    path: path,
    numbers: numbers,
    texts: texts,
    lists: lists,
    rows: rows,
    tables: tables,
    start: (r.from + r.at + line - 1) / line * line
  )
end
