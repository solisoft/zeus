# Batched DataLoader and TextLoader with deterministic shuffling, and the weights in
# a file, in pure Zeus.

# A single mini-batch of paired dense float tensors.
struct Batch
  x: Float32[]
  y: Float32[]
  size: Int
end

# Iterates over (x, y) samples stored flat in memory, with optional shuffling.
struct DataLoader
  x: Float32[]
  y: Float32[]
  in_dim: Int
  out_dim: Int
  count: Int
  batch_size: Int
  shuffle: Bool
  order: Int[]
  cursor: Int
  seed: Int

  def reset
    @cursor = 0
    if @shuffle
      # Fisher-Yates shuffle with a deterministic LCG.
      i = @count - 1
      while i > 0
        @seed = (@seed * 1664525 + 1013904223) % 2147483647
        j = @seed % (i + 1)
        tmp = @order[i]
        @order[i] = @order[j]
        @order[j] = tmp
        i -= 1
      end
    end
  end

  def has_next -> Bool
    @cursor < @count
  end

  def next_batch -> Batch
    size = [@batch_size, @count - @cursor].min
    let bx: Float32[] = Array.new(size * @in_dim, 0)
    let by: Float32[] = Array.new(size * @out_dim, 0)
    for b in 0...size
      idx = @order[@cursor + b]
      src_x = idx * @in_dim
      dst_x = b * @in_dim
      for j in 0...@in_dim
        bx[dst_x + j] = @x[src_x + j]
      end
      src_y = idx * @out_dim
      dst_y = b * @out_dim
      for j in 0...@out_dim
        by[dst_y + j] = @y[src_y + j]
      end
    end
    @cursor += size
    Batch.new(x: bx, y: by, size: size)
  end
end

def new_dataloader(x: Float32[], y: Float32[], in_dim: Int, out_dim: Int, batch_size: Int, shuffle: Bool, seed: Int) -> DataLoader
  count = x.length / in_dim
  assert(x.length == count * in_dim and y.length == count * out_dim and batch_size > 0)
  let order: Int[] = Array.new(count, 0)
  for i in 0...count
    order[i] = i
  end
  loader = DataLoader.new(
    x: x,
    y: y,
    in_dim: in_dim,
    out_dim: out_dim,
    count: count,
    batch_size: batch_size,
    shuffle: shuffle,
    order: order,
    cursor: 0,
    seed: seed
  )
  loader.reset
  loader
end

# A single mini-batch of integer token sequences (inputs and next-token targets).
struct TextBatch
  inputs: Int[]
  targets: Int[]
  batch_size: Int
  seq_len: Int

  # What the machine `me` of several takes: one text in `machines`, or none.
  def part(me: Int, machines: Int) -> TextBatch
    let inp: Int[] = []
    let tgt: Int[] = []
    count = 0
    for b in 0...@batch_size
      next if b % machines != me
      for at in b * @seq_len...(b + 1) * @seq_len
        inp.push(@inputs[at])
        tgt.push(@targets[at])
      end
      count += 1
    end
    TextBatch.new(inputs: inp, targets: tgt, batch_size: count, seq_len: @seq_len)
  end
end

# Samples (input, target) windows from raw bytes for autoregressive language models.
struct TextLoader
  data: Byte[]
  seq_len: Int
  batch_size: Int
  seed: Int

  def next_batch -> TextBatch
    let starts: Int[] = []
    for _ in 0...@batch_size
      @seed = _next_seed(@seed)
      starts.push(@seed % (@data.length - @seq_len))
    end
    _texts_at(starts, @seq_len) { |at| @data[at].to_i }
  end
end

def new_text_loader(text: String, seq_len: Int, batch_size: Int, seed: Int) -> TextLoader
  bytes = text.bytes
  assert(bytes.length > seq_len)
  TextLoader.new(data: bytes, seq_len: seq_len, batch_size: batch_size, seed: seed)
end

# The same from the numbers that a tokenizer gives, as that of `bpe.zs`.
struct TokenLoader
  data: Int[]
  seq_len: Int
  batch_size: Int
  seed: Int

  def next_batch -> TextBatch
    let starts: Int[] = []
    for _ in 0...@batch_size
      @seed = _next_seed(@seed)
      starts.push(@seed % (@data.length - @seq_len))
    end
    _texts_at(starts, @seq_len) { |at| @data[at] }
  end
end

def new_token_loader(ids: Int[], seq_len: Int, batch_size: Int, seed: Int) -> TokenLoader
  assert(ids.length > seq_len and seq_len > 0 and batch_size > 0)
  TokenLoader.new(data: ids, seq_len: seq_len, batch_size: batch_size, seed: seed)
end

def _next_seed(seed: Int) -> Int
  (seed * 1664525 + 1013904223) % 2147483647
end

# The texts of `seq_len` that begin at `starts`, and the same ones one place later. The
# block gives the token at a place.
def _texts_at(starts: Int[], seq_len: Int, token: Fn(Int) -> Int) -> TextBatch
  let inp: Int[] = Array.new(starts.length * seq_len, 0)
  let tgt: Int[] = Array.new(starts.length * seq_len, 0)
  for b in 0...starts.length
    at = b * seq_len
    for t in 0...seq_len
      inp[at + t] = token(starts[b] + t)
      tgt[at + t] = token(starts[b] + t + 1)
    end
  end
  TextBatch.new(inputs: inp, targets: tgt, batch_size: starts.length, seq_len: seq_len)
end

# The beginning of a text, to train on, and its end, a `part` of it, to measure on. The
# cut never falls inside a character.
def split_text(text: String, part: Float) -> String[]
  assert(part > 0.0 and part < 1.0)
  bytes = text.bytes
  cut = (bytes.length.to_f * (1.0 - part)).to_i
  while cut > 0 and cut < bytes.length and bytes[cut].to_i / 64 == 2
    cut -= 1
  end
  [bytes.slice(0, cut).to_s, bytes.slice(cut, bytes.length).to_s]
end

# Writes arrays one after the other. The file has another name until all is there,
# so a program that stops in the middle leaves the one before.
def save_arrays(path: String, arrays: Float32[][])
  part = "#{path}.part"
  File.write(part, "")
  for one in arrays
    File.append(part, one.to_bytes)
  end
  File.rename(part, path)
end

# Reads them back, in arrays of the same lengths.
def load_arrays(path: String, arrays: Float32[][])
  size = 0
  for one in arrays
    size += one.length * 4
  end
  throw "#{path} has #{File.size(path)} bytes, and this model takes #{size}" if File.size(path) != size

  at = 0
  for one in arrays
    arena
      read = Float32.from_bytes(File.read_part(path, at, one.length * 4).bytes)
      for i in 0...one.length
        one[i] = read[i]
      end
    end
    at += one.length * 4
  end
end
