# Lightweight property-based testing with automatic shrinking, in pure Zeus.
#
# Usage in `zeus test`:
#   res = check_ints(100, 12, -50, 50, 42) { |xs| xs.sort.sort == xs.sort }
#   assert(res.ok, res.report)
#
# When a property fails or throws, `check_int`, `check_ints`, `check_text`, and
# `check_f32s` shrink the counterexample toward the lower bound (or 0 when in
# range) while staying inside the requested domain.

# Deterministic LCG with prime modulus so low bits stay well-distributed.
struct Rng
  state: Int

  def next -> Int
    @state = (@state * 1_664_525 + 1_013_904_223) % 2_147_483_647
    @state
  end

  # A number of [lo, hi], which has at most 2_147_483_647 of them.
  def int(lo: Int, hi: Int) -> Int
    assert(hi >= lo)
    span = hi - lo + 1
    assert(span > 0 and span <= 2_147_483_647)
    lo + (@next % span)
  end

  def ints(max_len: Int, lo: Int, hi: Int) -> Int[]
    len = @int(0, max_len)
    let out: Int[] = Array.new(len, 0)
    for i in 0...len
      out[i] = @int(lo, hi)
    end
    out
  end

  def text(max_len: Int) -> String
    len = @int(0, max_len)
    let bytes: Byte[] = Array.new(len, 0)
    for i in 0...len
      bytes[i] = @int(32, 126).to_byte
    end
    bytes.to_s
  end

  def f32(lo: Float, hi: Float) -> Float32
    assert(hi >= lo)
    u = @next.to_f / 2_147_483_647.0
    (lo + u * (hi - lo)).to_f32
  end

  def f32s(len: Int, lo: Float, hi: Float) -> Float32[]
    let out: Float32[] = Array.new(len, 0)
    for i in 0...len
      out[i] = @f32(lo, hi)
    end
    out
  end
end

def new_rng(seed: Int) -> Rng
  s = seed.abs % 2_147_483_647
  s = 1 if s == 0
  Rng.new(state: s)
end

# Outcome of running a property test.
struct PropResult
  ok: Bool
  trial: Int
  seed: Int
  report: String
end

# Shrink target inside [lo, hi]: 0 if contained, otherwise the closest bound.
def _int_target(lo: Int, hi: Int) -> Int
  return 0 if lo <= 0 and hi >= 0
  return lo if lo > 0
  hi
end

def _f32_target(lo: Float, hi: Float) -> Float
  return 0.0 if lo <= 0.0 and hi >= 0.0
  return lo if lo > 0.0
  hi
end

# What is wrong with a value: nil when the property holds, "" when it says no,
# and otherwise the error that stopped it.
def _wrong<T>(x: T, pred: Fn(T) -> Bool) -> String?
  try
    return nil if pred(x)

    return ""
  catch e
    return ", error=#{e}"
  end
end

def _holds<T>(x: T, pred: Fn(T) -> Bool) -> Bool
  _wrong(x, pred) == nil
end

# A property gets a copy of its array, which it can change.
def _holds_ints(xs: Int[], pred: Fn(Int[]) -> Bool) -> Bool
  _holds(xs.slice(0, xs.length), pred)
end

def _holds_f32s(xs: Float32[], pred: Fn(Float32[]) -> Bool) -> Bool
  _holds(xs.slice(0, xs.length), pred)
end

# Shrink an integer counterexample toward `target` inside `[lo, hi]`.
def shrink_int(start: Int, lo: Int, hi: Int, pred: Fn(Int) -> Bool) -> Int
  target = _int_target(lo, hi)
  best = start
  if best != target and not _holds(target, pred)
    return target
  end
  improved = true
  while improved
    improved = false
    diff = best - target
    step = diff / 2
    while step != 0
      cand = best - step
      if cand >= lo and cand <= hi and cand != best and not _holds(cand, pred)
        best = cand
        improved = true
        break
      end
      step /= 2
    end
    if not improved and best != target
      cand = if best > target
        best - 1
      else
        best + 1
      end
      if cand >= lo and cand <= hi and not _holds(cand, pred)
        best = cand
        improved = true
      end
    end
  end
  best
end

# Shrink an `Int[]` by removing elements first, then shrinking each element inside `[lo, hi]`.
def shrink_ints(start: Int[], lo: Int, hi: Int, pred: Fn(Int[]) -> Bool) -> Int[]
  target = _int_target(lo, hi)
  best = start.slice(0, start.length)
  if best.length > 0 and not _holds_ints([], pred)
    return []
  end
  improved = true
  while improved
    improved = false
    for i in 0...best.length
      let cand: Int[] = []
      for j in 0...best.length
        cand.push(best[j]) if j != i
      end
      if not _holds_ints(cand, pred)
        best = cand
        improved = true
        break
      end
    end
  end
  for i in 0...best.length
    orig = best[i]
    step = (orig - target) / 2
    while step != 0
      cand = orig - step
      if cand >= lo and cand <= hi
        best[i] = cand
        if not _holds_ints(best, pred)
          orig = cand
        else
          best[i] = orig
        end
      end
      step /= 2
    end
    while best[i] != target
      cand = if best[i] > target
        best[i] - 1
      else
        best[i] + 1
      end
      if cand < lo or cand > hi
        break
      end
      best[i] = cand
      if not _holds_ints(best, pred)
        orig = cand
      else
        best[i] = orig
        break
      end
    end
  end
  best
end

# Shrink an ASCII `String` by removing bytes first, then simplifying bytes toward `'a'` / `' '`.
def shrink_text(start: String, pred: Fn(String) -> Bool) -> String
  best = start.bytes
  if best.length > 0 and not _holds("", pred)
    return ""
  end
  improved = true
  while improved
    improved = false
    for i in 0...best.length
      let cand: Byte[] = []
      for j in 0...best.length
        cand.push(best[j]) if j != i
      end
      if not _holds(cand.to_s, pred)
        best = cand
        improved = true
        break
      end
    end
  end
  let targets: Byte[] = [97.to_byte, 32.to_byte]
  for i in 0...best.length
    orig = best[i]
    for target in targets
      if orig != target
        best[i] = target
        if not _holds(best.to_s, pred)
          orig = target
          break
        else
          best[i] = orig
        end
      end
    end
  end
  best.to_s
end

# Shrink a `Float32[]` element-by-element toward `target` inside `[lo, hi]`.
def shrink_f32s(start: Float32[], lo: Float, hi: Float, pred: Fn(Float32[]) -> Bool) -> Float32[]
  target = _f32_target(lo, hi).to_f32
  best = start.slice(0, start.length)
  for i in 0...best.length
    orig = best[i]
    best[i] = target
    if not _holds_f32s(best, pred)
      next
    end
    cur = orig.to_f
    for _ in 0...12
      mid = (cur + target.to_f) * 0.5
      mid_f = mid.to_f32
      best[i] = mid_f
      if not _holds_f32s(best, pred)
        cur = mid
        orig = mid_f
      else
        best[i] = orig
        break
      end
    end
  end
  best
end

# Run `trials` integer cases in `[lo, hi]` with deterministic `seed`.
def check_int(trials: Int, lo: Int, hi: Int, seed: Int, pred: Fn(Int) -> Bool) -> PropResult
  assert(trials > 0)
  rng = new_rng(seed)
  for t in 0...trials
    x = rng.int(lo, hi)
    if not _holds(x, pred)
      shrunk = shrink_int(x, lo, hi, pred)
      return PropResult.new(
        ok: false,
        trial: t,
        seed: seed,
        report: "failed on trial #{t} (seed #{seed}): original=#{x}, shrunk=#{shrunk}#{_wrong(shrunk, pred) ?? ""}"
      )
    end
  end
  PropResult.new(ok: true, trial: trials, seed: seed, report: "")
end

# Run `trials` integer-array cases with length in `[0, max_len]` and items in `[lo, hi]`.
def check_ints(trials: Int, max_len: Int, lo: Int, hi: Int, seed: Int, pred: Fn(Int[]) -> Bool) -> PropResult
  assert(trials > 0)
  rng = new_rng(seed)
  for t in 0...trials
    xs = rng.ints(max_len, lo, hi)
    if not _holds_ints(xs, pred)
      shrunk = shrink_ints(xs, lo, hi, pred)
      return PropResult.new(
        ok: false,
        trial: t,
        seed: seed,
        report: "failed on trial #{t} (seed #{seed}): original=#{xs}, shrunk=#{shrunk}#{_wrong(shrunk.slice(0, shrunk.length), pred) ?? ""}"
      )
    end
  end
  PropResult.new(ok: true, trial: trials, seed: seed, report: "")
end

# Run `trials` ASCII string cases with length in `[0, max_len]`.
def check_text(trials: Int, max_len: Int, seed: Int, pred: Fn(String) -> Bool) -> PropResult
  assert(trials > 0)
  rng = new_rng(seed)
  for t in 0...trials
    s = rng.text(max_len)
    if not _holds(s, pred)
      shrunk = shrink_text(s, pred)
      return PropResult.new(
        ok: false,
        trial: t,
        seed: seed,
        report: "failed on trial #{t} (seed #{seed}): original=#{s.inspect}, shrunk=#{shrunk.inspect}#{_wrong(shrunk, pred) ?? ""}"
      )
    end
  end
  PropResult.new(ok: true, trial: trials, seed: seed, report: "")
end

# Run `trials` fixed-length `Float32[]` cases with values in `[lo, hi]`.
def check_f32s(trials: Int, len: Int, lo: Float, hi: Float, seed: Int, pred: Fn(Float32[]) -> Bool) -> PropResult
  assert(trials > 0)
  rng = new_rng(seed)
  for t in 0...trials
    xs = rng.f32s(len, lo, hi)
    if not _holds_f32s(xs, pred)
      shrunk = shrink_f32s(xs, lo, hi, pred)
      return PropResult.new(
        ok: false,
        trial: t,
        seed: seed,
        report: "failed on trial #{t} (seed #{seed}): original=#{xs}, shrunk=#{shrunk}#{_wrong(shrunk.slice(0, shrunk.length), pred) ?? ""}"
      )
    end
  end
  PropResult.new(ok: true, trial: trials, seed: seed, report: "")
end
