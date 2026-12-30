# Batched DataLoader and TextLoader with deterministic shuffling, in pure Zeus.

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
end

# Samples (input, target) windows from raw bytes for autoregressive language models.
struct TextLoader
  data: Byte[]
  seq_len: Int
  batch_size: Int
  seed: Int

  def next_batch -> TextBatch
    max_start = @data.length - @seq_len - 1
    assert(max_start >= 0)
    total = @batch_size * @seq_len
    let inp: Int[] = Array.new(total, 0)
    let tgt: Int[] = Array.new(total, 0)
    for b in 0...@batch_size
      @seed = (@seed * 1664525 + 1013904223) % 2147483647
      start = if max_start == 0
        0
      else
        @seed % (max_start + 1)
      end
      at = b * @seq_len
      for t in 0...@seq_len
        inp[at + t] = @data[start + t].to_i
        tgt[at + t] = @data[start + t + 1].to_i
      end
    end
    TextBatch.new(inputs: inp, targets: tgt, batch_size: @batch_size, seq_len: @seq_len)
  end
end

def new_text_loader(text: String, seq_len: Int, batch_size: Int, seed: Int) -> TextLoader
  bytes = text.bytes
  assert(bytes.length > seq_len)
  TextLoader.new(data: bytes, seq_len: seq_len, batch_size: batch_size, seed: seed)
end
