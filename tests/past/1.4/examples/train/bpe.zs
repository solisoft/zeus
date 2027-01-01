# Byte-level Byte Pair Encoding (BPE) tokenizer in pure Zeus.
#
# Starts from the 256 raw byte tokens and iteratively merges the most frequent
# adjacent pair up to `vocab_size`. Supports deterministic training, exact
# encode/decode roundtrips on any UTF-8 string, and files that are checked when read.

struct BpeTokenizer
  vocab_size: Int
  left: Int[]
  right: Int[]

  # Encode UTF-8 text into BPE token IDs by replaying merges in learned rank order.
  def encode(text: String) -> Int[]
    raw = text.bytes
    let ids: Int[] = Array.new(raw.length, 0)
    for i in 0...raw.length
      ids[i] = raw[i].to_i
    end
    n = ids.length
    for r in 0...@left.length
      break if n < 2

      n = _merge_pair(ids, n, @left[r], @right[r], 256 + r)
    end
    ids.slice(0, n)
  end

  # Decode token IDs back to raw bytes and a String. Fails on out-of-range IDs.
  def decode(ids: Int[]) -> String
    let pieces: Byte[][] = []
    for byte_val in 0...256
      pieces.push([byte_val.to_byte])
    end
    for r in 0...@left.length
      lp = pieces[@left[r]]
      rp = pieces[@right[r]]
      let joined: Byte[] = Array.new(lp.length + rp.length, 0.to_byte)
      for i in 0...lp.length
        joined[i] = lp[i]
      end
      for i in 0...rp.length
        joined[lp.length + i] = rp[i]
      end
      pieces.push(joined)
    end
    let out: Byte[] = []
    for id in ids
      assert(id >= 0 and id < @vocab_size)
      piece = pieces[id]
      for b in piece
        out.push(b)
      end
    end
    out.to_s
  end

  # The merges as bytes, for a file. `unpack_bpe` reads them.
  def pack -> Byte[]
    let all: Int[] = [@vocab_size, @left.length]
    for one in @left
      all.push(one)
    end
    for one in @right
      all.push(one)
    end
    all.to_bytes
  end

  # The file has another name until all is there, so a program that stops in the middle
  # leaves the one before.
  def save(path: String)
    part = "#{path}.part"
    File.write(part, @pack)
    File.rename(part, path)
  end
end

# Merges in place in the first `n` of `ids`, and gives how many are left.
def _merge_pair(ids: Int[], n: Int, a: Int, b: Int, merged: Int) -> Int
  i = 0
  to = 0
  while i < n
    if i + 1 < n and ids[i] == a and ids[i + 1] == b
      ids[to] = merged
      i += 2
    else
      ids[to] = ids[i]
      i += 1
    end
    to += 1
  end
  to
end

def _hash_pair(key: Int, mask: Int) -> Int
  h = key ^ (key >> 16)
  h = (h * 73_244_475) & 4_294_967_295
  (h ^ (h >> 16)) & mask
end

# Find the most frequent adjacent pair in the first `n` of `ids`, and the smallest of
# those that come as often. `keys` and `counts` are the table to count in.
# Returns [best_a, best_b, best_count].
def _best_pair(ids: Int[], n: Int, stride: Int, keys: Int[], counts: Int[]) -> Int[]
  if n < 2
    return [-1, -1, 0]
  end
  mask = keys.length - 1
  for i in 0...keys.length
    keys[i] = -1
  end
  best_key = -1
  best_count = 0
  for i in 0...(n - 1)
    key = ids[i] * stride + ids[i + 1]
    slot = _hash_pair(key, mask)
    while keys[slot] != -1 and keys[slot] != key
      slot = (slot + 1) & mask
    end
    if keys[slot] == -1
      keys[slot] = key
      counts[slot] = 1
    else
      counts[slot] += 1
    end
    c = counts[slot]
    if c > best_count or (c == best_count and (best_key == -1 or key < best_key))
      best_count = c
      best_key = key
    end
  end
  if best_count < 2
    return [-1, -1, best_count]
  end
  [best_key / stride, best_key % stride, best_count]
end

# Train a byte-level BPE tokenizer on `text` up to `vocab_size` (>= 256).
# Stops early if no adjacent pair occurs at least twice.
def train_bpe(text: String, vocab_size: Int) -> BpeTokenizer
  assert(vocab_size >= 256)
  raw = text.bytes
  let ids: Int[] = Array.new(raw.length, 0)
  for i in 0...raw.length
    ids[i] = raw[i].to_i
  end
  n = ids.length
  # One table for all the merges: it is the largest thing here.
  cap = 16
  while cap < n * 2
    cap *= 2
  end
  let keys: Int[] = Array.new(cap, -1)
  let counts: Int[] = Array.new(cap, 0)
  let left: Int[] = []
  let right: Int[] = []
  max_merges = vocab_size - 256
  for r in 0...max_merges
    best = _best_pair(ids, n, 256 + r, keys, counts)
    break if best[2] < 2
    a = best[0]
    b = best[1]
    left.push(a)
    right.push(b)
    n = _merge_pair(ids, n, a, b, 256 + r)
  end
  BpeTokenizer.new(vocab_size: 256 + left.length, left: left, right: right)
end

# More bytes than this in all the tokens together is not a tokenizer: a small file can
# say that each token is twice the one before.
const MAX_TOKEN_BYTES = 67_108_864

# The tokenizer that `pack` gave these bytes, or an error.
def unpack_bpe(bytes: Byte[]) -> BpeTokenizer
  throw "a tokenizer has whole numbers, not #{bytes.length} bytes" if bytes.length < 16 or bytes.length % 8 != 0

  all = Int.from_bytes(bytes)
  merges = (all.length - 2) / 2
  throw "this tokenizer does not have the length that it says" if all[1] != merges or all.length != 2 + 2 * merges
  throw "a tokenizer of #{merges} merges has #{256 + merges} tokens, not #{all[0]}" if all[0] != 256 + merges

  left = all.slice(2, 2 + merges)
  right = all.slice(2 + merges, all.length)
  let sizes: Int[] = Array.new(256, 1)
  total = 256
  for r in 0...merges
    known = 256 + r
    throw "the merge #{r} needs a token that comes after it" if left[r] < 0 or left[r] >= known or right[r] < 0 or right[r] >= known

    sizes.push(sizes[left[r]] + sizes[right[r]])
    total += sizes[known]
    throw "the tokens are too long" if total > MAX_TOKEN_BYTES
  end
  BpeTokenizer.new(vocab_size: 256 + merges, left: left, right: right)
end

def load_bpe(path: String) -> BpeTokenizer
  unpack_bpe(File.read(path).bytes)
end
