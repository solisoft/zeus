# Tests of the autograd engine, the optimizers, the schedule and the loaders.
import "data.zs"
import "optim.zs"
import "tensor.zs"

def near(actual: Float, expected: Float, by: Float)
  assert((actual - expected).abs <= by, "#{actual} is not #{expected}")
end

# Numbers from 0.3 to 1.3, of both signs: a small change of one of them does not
# go through the corner of `relu`.
def numbers(count: Int, seed: Int) -> Float32[]
  let out: Float32[] = Array.new(count, 0)
  s = seed * 7_919 + 1
  for i in 0...count
    s = (s * 1_103_515_245 + 12_345) % 2_147_483_648
    x = 0.3 + s.to_f / 2_147_483_648.0
    x = -x if s / 65_536 % 2 == 1
    out[i] = x.to_f32
  end
  out
end

# One number that depends on each element of a tensor in another way.
def weighed(t: Tape, id: Int) -> Int
  node = t.nodes[id]
  t.sum_all(t.mul(id, t.value(node.rows, node.cols, numbers(node.data.length, 99))))
end

# Compares the gradient of every element of every input with what a small change
# of this element does to the loss that `graph` gives.
def check_gradients(shapes: Int[][], graph: Fn(Tape, Int[]) -> Int)
  let data: Float32[][] = []
  for shape in shapes
    data.push(numbers(shape[0] * shape[1], data.length + 1))
  end
  tape = new_tape()
  let ids: Int[] = []
  for k in 0...shapes.length
    ids.push(tape.param(shapes[k][0], shapes[k][1], data[k]))
  end
  tape.backward(graph(tape, ids))

  eps = 0.01
  for k in 0...shapes.length
    for i in 0...data[k].length
      was = data[k][i]
      let losses: Float[] = []
      for change in [eps, -eps]
        data[k][i] = (was.to_f + change).to_f32
        t = new_tape()
        let again: Int[] = []
        for m in 0...shapes.length
          again.push(t.param(shapes[m][0], shapes[m][1], data[m]))
        end
        losses.push(t.item(graph(t, again)))
      end
      data[k][i] = was
      expected = (losses[0] - losses[1]) / (2.0 * eps)
      near(tape.nodes[ids[k]].grad[i].to_f, expected, 0.003 + expected.abs * 0.01)
    end
  end
end

test("gradients of add, add_bias, sub, mul and scale") do
  check_gradients([[2, 3], [2, 3]]) { |t, p| weighed(t, t.add(p[0], p[1])) }
  check_gradients([[2, 3], [1, 3]]) { |t, p| weighed(t, t.add_bias(p[0], p[1])) }
  check_gradients([[2, 3], [2, 3]]) { |t, p| weighed(t, t.sub(p[0], p[1])) }
  check_gradients([[2, 3], [2, 3]]) { |t, p| weighed(t, t.mul(p[0], p[1])) }
  check_gradients([[2, 3]]) { |t, p| weighed(t, t.scale(p[0], -1.5)) }
end

test("gradients of matmul") do
  check_gradients([[2, 3], [3, 4]]) { |t, p| weighed(t, t.matmul(p[0], p[1])) }
  check_gradients([[9, 5], [5, 11]]) { |t, p| weighed(t, t.matmul(p[0], p[1])) }
end

test("gradients of relu, silu, tanh_op and rmsnorm") do
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.relu(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.silu(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.tanh_op(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.rmsnorm(p[0], 0.00001)) }
end

test("gradients of embedding, sum_all, mean_all and the losses") do
  check_gradients([[4, 3]]) { |t, p| weighed(t, t.embedding(p[0], [1, 3, 1])) }
  check_gradients([[2, 3]]) { |t, p| t.sum_all(p[0]) }
  check_gradients([[2, 3]]) { |t, p| t.mean_all(p[0]) }
  check_gradients([[2, 3], [2, 3]]) { |t, p| t.mse_loss(p[0], p[1]) }
  check_gradients([[3, 4]]) { |t, p| t.cross_entropy_rows(p[0], [2, 0, 1]) }
end

test("gradients of gelu, mul_row, rmsnorm_weighted, layernorm, rope, swiglu, dropout, masked CE and lora") do
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.gelu(p[0])) }
  check_gradients([[3, 4], [1, 4]]) { |t, p| weighed(t, t.mul_row(p[0], p[1])) }
  check_gradients([[3, 4], [1, 4]]) { |t, p| weighed(t, t.rmsnorm_weighted(p[0], p[1], 0.00001)) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.layernorm(p[0], 0.00001)) }
  check_gradients([[3, 4], [1, 4], [1, 4]]) { |t, p| weighed(t, t.layernorm_weighted(p[0], p[1], p[2], 0.00001)) }
  check_gradients([[4, 4]]) { |t, p| t.cross_entropy_masked(p[0], [2, -1, 0, -1], -1) }
  check_gradients([[4, 6]]) { |t, p| weighed(t, t.rope(p[0])) }
  check_gradients([[3, 8], [3, 8], [3, 8]]) { |t, p| weighed(t, t.multihead_causal_attention_rope(p[0], p[1], p[2], 2)) }
  check_gradients([[2, 3], [3, 4], [3, 4]]) { |t, p| weighed(t, t.swiglu(p[0], p[1], p[2])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.dropout(p[0], 0.3, 42, true)) }
  # LoRA: only x, a, and b receive gradients; w_frozen stays untouched.
  frozen = numbers(12, 77)
  check_gradients([[2, 3], [3, 2], [2, 4]]) do |t, p|
    weighed(t, t.lora_linear(p[0], t.value(3, 4, frozen), p[1], p[2], 0.5))
  end
  # Dropout in eval mode is the exact identity node.
  te = new_tape()
  xe = te.value(2, 2, [1.0, 2.0, 3.0, 4.0])
  assert_eq(te.dropout(xe, 0.5, 7, false), xe)
end

test("known values of rope, dropout, swiglu and lora_linear") do
  # RoPE: row 0 is identity (angle=0); row 1 rotates pair (1, 0) by (cos(1), sin(1)).
  tr = new_tape()
  yr = tr.rope(tr.value(2, 2, [3.0, 4.0, 1.0, 0.0]))
  dr = tr.nodes[yr].data
  near(dr[0].to_f, 3.0, 0.0001)
  near(dr[1].to_f, 4.0, 0.0001)
  near(dr[2].to_f, Math.cos(1.0), 0.0001)
  near(dr[3].to_f, Math.sin(1.0), 0.0001)

  # Dropout at 0.5 actually drops elements, scales survivors by 2.0, and varies across seeds.
  td = new_tape()
  let ones: Float32[] = Array.new(64, 1.0).map { |x| x.to_f32 }
  d1 = td.nodes[td.dropout(td.value(1, 64, ones), 0.5, 1, true)].data
  d2 = td.nodes[td.dropout(td.value(1, 64, ones), 0.5, 2, true)].data
  zeros = 0
  diffs = 0
  for i in 0...64
    assert(d1[i] == 0 or d1[i] == 2)
    zeros += 1 if d1[i] == 0
    diffs += 1 if d1[i] != d2[i]
  end
  assert(zeros > 15 and zeros < 50)
  assert(diffs > 15)

  # SwiGLU: silu(2) * 3 for [[1]] @ [[2]] and [[1]] @ [[3]].
  ts = new_tape()
  ys = ts.swiglu(ts.value(1, 1, [1.0]), ts.value(1, 1, [2.0]), ts.value(1, 1, [3.0]))
  near(ts.nodes[ys].data[0].to_f, 2.0 / (1.0 + Math.exp(-2.0)) * 3.0, 0.0001)

  # LoRA: base (1*10) + scale (0.5) * (1*2*3) = 13.0.
  tl = new_tape()
  yl = tl.lora_linear(tl.value(1, 1, [1.0]), tl.value(1, 1, [10.0]), tl.value(1, 1, [2.0]), tl.value(1, 1, [3.0]), 0.5)
  near(tl.nodes[yl].data[0].to_f, 13.0, 0.0001)

  # RMSNorm weighted: x = [3, 4] -> rms = sqrt(12.5); gamma = [2, 10].
  tn = new_tape()
  yn = tn.rmsnorm_weighted(tn.value(1, 2, [3.0, 4.0]), tn.value(1, 2, [2.0, 10.0]), 0.0)
  rms = 12.5.sqrt
  near(tn.nodes[yn].data[0].to_f, 6.0 / rms, 0.0001)
  near(tn.nodes[yn].data[1].to_f, 40.0 / rms, 0.0001)

  # LayerNorm weighted: [1, 3] -> [-1, 1], then gamma=[2, 5], beta=[10, -1] -> [8, 4].
  tln = new_tape()
  yln = tln.layernorm_weighted(tln.value(1, 2, [1.0, 3.0]), tln.value(1, 2, [2.0, 5.0]), tln.value(1, 2, [10.0, -1.0]), 0.0)
  near(tln.nodes[yln].data[0].to_f, 8.0, 0.0001)
  near(tln.nodes[yln].data[1].to_f, 4.0, 0.0001)

  # Masked cross-entropy matches unmasked when active, zeroes ignored gradients, and rejects all-ignored.
  tce = new_tape()
  logits_ce = tce.param(3, 3, [1.0, 2.0, 0.5, 9.0, -3.0, 2.0, 0.2, -0.4, 1.5])
  loss_m = tce.cross_entropy_masked(logits_ce, [1, -100, 2], -100)
  tce.backward(loss_m)
  tref = new_tape()
  logits_ref = tref.param(2, 3, [1.0, 2.0, 0.5, 0.2, -0.4, 1.5])
  loss_ref = tref.cross_entropy_rows(logits_ref, [1, 2])
  tref.backward(loss_ref)
  near(tce.item(loss_m), tref.item(loss_ref), 0.00001)
  for c in 0...3
    near(tce.nodes[logits_ce].grad[c].to_f, tref.nodes[logits_ref].grad[c].to_f, 0.00001)
    assert_eq(tce.nodes[logits_ce].grad[3 + c], 0.0)
    near(tce.nodes[logits_ce].grad[6 + c].to_f, tref.nodes[logits_ref].grad[3 + c].to_f, 0.00001)
  end
  all_ignored = false
  try
    tce.cross_entropy_masked(logits_ce, [-100, -100, -100], -100)
  catch
    all_ignored = true
  end
  assert(all_ignored)

  # Dropout across 160 consecutive seeds must not pin or skip any slot.
  let counts: Int[] = Array.new(64, 0)
  for s in 1..160
    tdd = new_tape()
    dd = tdd.nodes[tdd.dropout(tdd.value(1, 64, ones), 0.25, s, true)].data
    for i in 0...64
      counts[i] += 1 if dd[i] == 0
    end
  end
  for i in 0...64
    assert(counts[i] > 5 and counts[i] < 80, "slot #{i} dropped #{counts[i]}/160 times")
  end
end

# Explicit reference for multi-head causal attention with per-head RoPE.
def attend_rope(q: Float32[], k: Float32[], v: Float32[], rows: Int, dim: Int, heads: Int) -> Float[]
  width = dim / heads
  half = width / 2
  let qr: Float[] = Array.new(rows * dim, 0.0)
  let kr: Float[] = Array.new(rows * dim, 0.0)
  for r in 0...rows
    for h in 0...heads
      at = r * dim + h * width
      for p in 0...half
        freq = 1.0 / 10000.0.pow((2 * p).to_f / width.to_f)
        angle = r.to_f * freq
        cs = Math.cos(angle)
        sn = Math.sin(angle)
        qx0 = q[at + p * 2].to_f
        qx1 = q[at + p * 2 + 1].to_f
        qr[at + p * 2] = qx0 * cs - qx1 * sn
        qr[at + p * 2 + 1] = qx0 * sn + qx1 * cs
        kx0 = k[at + p * 2].to_f
        kx1 = k[at + p * 2 + 1].to_f
        kr[at + p * 2] = kx0 * cs - kx1 * sn
        kr[at + p * 2 + 1] = kx0 * sn + kx1 * cs
      end
    end
  end
  let out: Float[] = Array.new(rows * dim, 0.0)
  for row in 0...rows
    for h in 0...heads
      let parts: Float[] = []
      for other in 0..row
        dot = 0.0
        for c in h * width...(h + 1) * width
          dot += qr[row * dim + c] * kr[other * dim + c]
        end
        parts.push(Math.exp(dot / width.to_f.sqrt))
      end
      for other in 0..row
        for c in h * width...(h + 1) * width
          out[row * dim + c] += parts[other] / parts.sum * v[other * dim + c].to_f
        end
      end
    end
  end
  out
end

test("multihead_causal_attention_rope, against its definition") do
  q = numbers(24, 1)
  k = numbers(24, 2)
  v = numbers(24, 3)
  t = new_tape()
  y = t.multihead_causal_attention_rope(t.value(3, 8, q), t.value(3, 8, k), t.value(3, 8, v), 2)
  want = attend_rope(q, k, v, 3, 8, 2)
  for i in 0...24
    near(t.nodes[y].data[i].to_f, want[i], 0.00001)
  end
end

test("sample_logits handles greedy, top-k, uniformity and fast no-top-k path") do
  let logits: Float32[] = [0.1, 3.5, 1.2, 2.8, -1.0]
  assert_eq(sample_logits(logits, 0, 5, 0.0, 0, 1), 1)
  assert_eq(sample_logits(logits, 0, 5, 1.0, 1, 1), 1)
  for s in 1...40
    tok = sample_logits(logits, 0, 5, 1.2, 2, s)
    assert(tok == 1 or tok == 3)
  end

  # Uniform distribution over 100 equal logits must hit many distinct tokens on consecutive seeds.
  let flat: Float32[] = Array.new(100, 0.0).map { |x| x.to_f32 }
  let seen: Bool[] = Array.new(100, false)
  for s in 1...40
    seen[sample_logits(flat, 0, 100, 1.0, 0, s)] = true
  end
  distinct = 0
  for ok in seen
    distinct += 1 if ok
  end
  assert(distinct >= 20, "expected >= 20 distinct draws, got #{distinct}")

  # Low temperature concentrates strongly on the max logit; high temperature spreads out.
  let skewed: Float32[] = [0.0, 1.0, 2.0, -100.0]
  cold_top = 0
  hot_top = 0
  cold_k = 0
  hot_k = 0
  for s in 1...60
    cold_top += 1 if sample_logits(skewed, 0, 4, 0.2, 0, s) == 2
    hot_top += 1 if sample_logits(skewed, 0, 4, 5.0, 0, s) == 2
    tk_cold = sample_logits(skewed, 0, 4, 0.2, 3, s)
    tk_hot = sample_logits(skewed, 0, 4, 5.0, 3, s)
    assert(tk_cold != 3 and tk_hot != 3)
    cold_k += 1 if tk_cold == 2
    hot_k += 1 if tk_hot == 2
  end
  assert(cold_top > 50 and hot_top < 35, "expected cold_top (#{cold_top}) > 50 and hot_top (#{hot_top}) < 35")
  assert(cold_k > 50 and hot_k < 35, "expected cold_k (#{cold_k}) > 50 and hot_k (#{hot_k}) < 35")

  # Non-zero row offset selects from the right row.
  let two_rows: Float32[] = [5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 4.0, 3.0, -100.0, -100.0]
  assert_eq(sample_logits(two_rows, 0, 5, 0.0, 0, 1), 0)
  assert_eq(sample_logits(two_rows, 1, 5, 0.0, 0, 1), 1)
  for s in 1...30
    tok = sample_logits(two_rows, 1, 5, 1.0, 2, s)
    assert(tok == 1 or tok == 2)
  end
end

# How often `sample_top_p` gives each token of the second row of `chances`, in 2,000 draws.
def top_p_counts(chances: Float[], temp: Float, top_k: Int, top_p: Float) -> Int[]
  cols = chances.length
  let logits: Float32[] = Array.new(cols * 2, 0)
  for c in 0...cols
    logits[cols + c] = Math.log(chances[c]).to_f32
  end
  let counts: Int[] = Array.new(cols, 0)
  for seed in 0...2000
    counts[sample_top_p(logits, 1, cols, temp, top_k, top_p, seed)] += 1
  end
  counts
end

def about(count: Int, chance: Float)
  near(count.to_f / 2000.0, chance, 0.04)
end

test("sample_top_p gives each token its chance") do
  chances = [0.2, 0.4, 0.1, 0.3]
  # 0.4 and 0.3 reach 0.6 together, and share all the draws.
  two = top_p_counts(chances, 1.0, 0, 0.6)
  assert_eq([two[0], two[2]], [0, 0])
  about(two[1], 0.4 / 0.7)
  about(two[3], 0.3 / 0.7)
  assert_eq(top_p_counts(chances, 1.0, 0, 0.35), [0, 2000, 0, 0])

  # `top_k` keeps three, of which `top_p` keeps two: 0.4 and 0.3 are 0.78 of 0.9.
  three = top_p_counts(chances, 1.0, 3, 1.0)
  assert_eq(three[2], 0)
  about(three[0], 0.2 / 0.9)
  both = top_p_counts(chances, 1.0, 3, 0.75)
  assert_eq([both[0], both[2]], [0, 0])
  about(both[1], 0.4 / 0.7)

  # All of them, and a temperature that squares the chances.
  all = top_p_counts(chances, 1.0, 0, 1.0)
  for c in 0...4
    about(all[c], chances[c])
  end
  cold = top_p_counts(chances, 0.5, 0, 0.99)
  about(cold[1], 0.16 / 0.3)
  about(cold[0], 0.04 / 0.3)
  assert_eq(top_p_counts(chances, 0.0, 0, 0.5), [0, 2000, 0, 0])
end

test("GradAccum gives the gradient of the whole batch, twice") do
  w = numbers(6, 5)
  accum = grad_accum_for([w])
  for round in 1..2
    x = numbers(8, 12 * round)
    y = numbers(12, 34 * round)
    whole = new_tape()
    whole_w = whole.param(2, 3, w)
    whole.backward(whole.mse_loss(whole.matmul(whole.value(4, 2, x), whole_w), whole.value(4, 3, y)))

    accum.zero
    for half in 0...2
      t = new_tape()
      part = t.matmul(t.value(2, 2, x.slice(half * 4, half * 4 + 4)), t.param(2, 3, w))
      t.backward(t.mse_loss(part, t.value(2, 3, y.slice(half * 6, half * 6 + 6))))
      accum.accumulate(t)
    end
    applied = new_tape()
    applied_w = applied.param(2, 3, w)
    accum.apply_to(applied)
    for i in 0...6
      near(applied.nodes[applied_w].grad[i].to_f, whole.nodes[whole_w].grad[i].to_f, 0.00001)
    end
  end
end

test("AdamW save_state and load_state restore state and reject mismatched shapes") do
  path = "#{getenv("TMPDIR") ?? "."}/zeus-adamw-#{(clock() * 1_000_000.0).to_i}.bin"
  let wa: Float32[][] = [[2.0, -1.0], [3.0]]
  oa = adamw_for(wa, 0.1, 0.01)
  arena
    ta = new_tape()
    pa = ta.param(1, 2, wa[0])
    pb = ta.param(1, 1, wa[1])
    ta.nodes[pa].grad[0] = 0.5
    ta.nodes[pa].grad[1] = -0.25
    ta.nodes[pb].grad[0] = 1.0
    oa.step(ta)
  end
  oa.save_state(path)

  let wb: Float32[][] = [[2.0, -1.0], [3.0]]
  ob = adamw_for(wb, 0.1, 0.01)
  ob.load_state(path)
  assert_eq(ob.done, oa.done)
  assert_eq(ob.m[0], oa.m[0])
  assert_eq(ob.v[1], oa.v[1])

  # Mismatched layout ([1, 2] instead of [2, 1]) must fail without changing `done`, `m`, or `v`.
  let wc: Float32[][] = [[0.0], [0.0, 0.0]]
  oc = adamw_for(wc, 0.1, 0.01)
  oc.done = 7
  oc.m[0][0] = 9.0
  oc.m[1][0] = -3.0
  oc.v[1][1] = 4.0
  failed = false
  try
    oc.load_state(path)
  catch
    failed = true
  end
  File.delete(path)
  assert(failed)
  assert_eq(oc.done, 7)
  assert_eq(oc.m[0], [9.0])
  assert_eq(oc.m[1], [-3.0, 0.0])
  assert_eq(oc.v[1], [0.0, 4.0])
end

test("large non-square matmul (250x300x260) matches direct product in forward and backward") do
  m = 250
  k = 300
  n = 260
  a = rand_weights(m, k, 11)
  b = rand_weights(k, n, 23)
  tg = rand_weights(m, n, 37)
  arena
    t = new_tape()
    ta = t.param(m, k, a)
    tb = t.param(k, n, b)
    y = t.matmul(ta, tb)
    loss = t.sum_all(t.mul(y, t.value(m, n, tg)))
    t.backward(loss)

    # Verify forward at origin, off-diagonal, and last element.
    y_rows = [0, 17, m - 1]
    y_cols = [0, 213, n - 1]
    for idx in 0...3
      r = y_rows[idx]
      c = y_cols[idx]
      let dot: Float = 0.0
      for p in 0...k
        dot += a[r * k + p].to_f * b[p * n + c].to_f
      end
      near(t.nodes[y].data[r * n + c].to_f, dot, 0.0001 + dot.abs * 0.001)
    end

    # Verify dA and dB at off-diagonal positions against exact sums (dL/dy = tg).
    da_rows = [0, 42, 189]
    da_cols = [0, 137, 271]
    for idx in 0...3
      r = da_rows[idx]
      p = da_cols[idx]
      let expected: Float = 0.0
      for c in 0...n
        expected += tg[r * n + c].to_f * b[p * n + c].to_f
      end
      near(t.nodes[ta].grad[r * k + p].to_f, expected, 0.00001 + expected.abs * 0.001)
    end

    db_rows = [0, 19, 255]
    db_cols = [0, 203, 241]
    for idx in 0...3
      p = db_rows[idx]
      c = db_cols[idx]
      let expected: Float = 0.0
      for r in 0...m
        expected += a[r * k + p].to_f * tg[r * n + c].to_f
      end
      near(t.nodes[tb].grad[p * n + c].to_f, expected, 0.00001 + expected.abs * 0.001)
    end
  end
end

test("a tensor that is used twice gets both gradients") do
  check_gradients([[2, 2]]) { |t, p| weighed(t, t.matmul(p[0], t.add(p[0], p[0]))) }
end

test("gradients of transpose, softmax_rows, causal_mask, slice_cols and concat_cols") do
  check_gradients([[2, 3]]) { |t, p| weighed(t, t.transpose(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.softmax_rows(p[0])) }
  check_gradients([[3, 3]]) { |t, p| weighed(t, t.softmax_rows(t.causal_mask(p[0]))) }
  check_gradients([[2, 5]]) { |t, p| weighed(t, t.slice_cols(p[0], 1, 3)) }
  check_gradients([[2, 3], [2, 2]]) { |t, p| weighed(t, t.concat_cols(p[0], p[1])) }
end

test("gradients of attention, with one head and with two") do
  check_gradients([[3, 4], [3, 4], [3, 4]]) { |t, p| weighed(t, t.causal_attention(p[0], p[1], p[2])) }
  check_gradients([[3, 4], [3, 4], [3, 4]]) { |t, p| weighed(t, t.multihead_causal_attention(p[0], p[1], p[2], 2)) }
end

# What attention is, written out: each head has its own columns, and a row looks at
# those up to its own.
def attend(q: Float32[], k: Float32[], v: Float32[], rows: Int, dim: Int, heads: Int) -> Float[]
  width = dim / heads
  let out: Float[] = Array.new(rows * dim, 0.0)
  for row in 0...rows
    for h in 0...heads
      let parts: Float[] = []
      for other in 0..row
        dot = 0.0
        for c in h * width...(h + 1) * width
          dot += (q[row * dim + c] * k[other * dim + c]).to_f
        end
        parts.push(Math.exp(dot / width.to_f.sqrt))
      end
      for other in 0..row
        for c in h * width...(h + 1) * width
          out[row * dim + c] += parts[other] / parts.sum * v[other * dim + c].to_f
        end
      end
    end
  end
  out
end

test("attention, against its definition") do
  q = numbers(24, 1)
  k = numbers(24, 2)
  v = numbers(24, 3)
  for heads in [1, 2, 3]
    t = new_tape()
    y = t.multihead_causal_attention(t.value(4, 6, q), t.value(4, 6, k), t.value(4, 6, v), heads)
    want = attend(q, k, v, 4, 6, heads)
    for i in 0...24
      near(t.nodes[y].data[i].to_f, want[i], 0.00001)
    end
  end
end

test("no gradient of causal_mask goes to what it hides") do
  t = new_tape()
  a = t.param(2, 2, [1.0, 2.0, 3.0, 4.0])
  t.backward(t.sum_all(t.causal_mask(a)))
  assert_eq(t.nodes[a].grad, [1.0, 0.0, 1.0, 1.0])
end

test("a row of attention does not see the rows after it") do
  let seen: Float32[][] = []
  for last in [1.0, 50.0]
    t = new_tape()
    x = numbers(12, 1)
    for c in 8...12
      x[c] = last.to_f32
    end
    y = t.multihead_causal_attention(t.value(3, 4, x), t.value(3, 4, x), t.value(3, 4, x), 2)
    seen.push(t.nodes[y].data)
  end
  assert_eq(seen[0].slice(0, 8), seen[1].slice(0, 8))
  assert(seen[0].slice(8, 12) != seen[1].slice(8, 12))
end

test("tanh_op of a large number is 1") do
  t = new_tape()
  a = t.param(1, 3, [400.0, -400.0, 100000.0])
  y = t.tanh_op(a)
  t.backward(t.sum_all(y))
  assert_eq(t.nodes[y].data, [1.0, -1.0, 1.0])
  assert_eq(t.nodes[a].grad, [0.0, 0.0, 0.0])
end

# The weight 2.0 after a step with each of these gradients.
def after(weights: Float32[][], gradients: Float[], step: Fn(Tape) -> Void) -> Float
  for g in gradients
    t = new_tape()
    w = t.param(1, 1, weights[0])
    t.nodes[w].grad[0] = g.to_f32
    step(t)
  end
  weights[0][0].to_f
end

test("a step of each optimizer, with weight decay") do
  let a: Float32[][] = [[2.0]]
  sgd = sgd_for(a, 0.1, 0.9, 0.1)
  near(after(a, [0.5]) { |t| sgd.step(t) }, 1.93, 0.00001)
  near(after(a, [0.5]) { |t| sgd.step(t) }, 1.7977, 0.00001)

  let b: Float32[][] = [[2.0]]
  adamw = adamw_for(b, 0.1, 0.1)
  near(after(b, [0.5]) { |t| adamw.step(t) }, 1.88, 0.00001)
  near(after(b, [1.0]) { |t| adamw.step(t) }, 1.764682, 0.00001)

  let c: Float32[][] = [[2.0]]
  rmsprop = rmsprop_for(c, 0.1)
  near(after(c, [0.5]) { |t| rmsprop.step(t) }, 1.0, 0.00001)
end

test("clip_grad_norm") do
  t = new_tape()
  a = t.param(1, 1, [0.0])
  b = t.param(1, 1, [0.0])
  t.nodes[a].grad[0] = 3.0
  t.nodes[b].grad[0] = 4.0
  near(clip_grad_norm(t, 10.0), 5.0, 0.00001)
  near(t.nodes[a].grad[0].to_f, 3.0, 0.00001)
  near(clip_grad_norm(t, 1.0), 5.0, 0.00001)
  near(t.nodes[a].grad[0].to_f, 0.6, 0.00001)
  near(t.nodes[b].grad[0].to_f, 0.8, 0.00001)
end

test("cosine_lr warms up, then follows a cosine") do
  near(cosine_lr(0, 110, 0.01, 0.001, 10), 0.001, 0.0000001)
  near(cosine_lr(9, 110, 0.01, 0.001, 10), 0.01, 0.0000001)
  near(cosine_lr(35, 110, 0.01, 0.001, 10), 0.008681981, 0.0000001)
  near(cosine_lr(60, 110, 0.01, 0.001, 10), 0.0055, 0.0000001)
  near(cosine_lr(110, 110, 0.01, 0.001, 10), 0.001, 0.0000001)
end

# The first number of each sample of an epoch. The others say if the sample is whole.
def epoch(given: DataLoader) -> Int[]
  loader = given
  let seen: Int[] = []
  loader.reset
  while loader.has_next
    batch = loader.next_batch
    assert_eq(batch.x.length, batch.size * 2)
    assert_eq(batch.y.length, batch.size)
    for i in 0...batch.size
      assert_eq(batch.x[i * 2 + 1], batch.x[i * 2] * 10)
      assert_eq(batch.y[i], batch.x[i * 2] * 100)
      seen.push(batch.x[i * 2].to_i)
    end
  end
  seen
end

test("DataLoader gives each sample once, and shuffles in the same way for the same seed") do
  let x: Float32[] = []
  let y: Float32[] = []
  let all: Int[] = []
  for i in 0...11
    x.push(i.to_f32)
    x.push((i * 10).to_f32)
    y.push((i * 100).to_f32)
    all.push(i)
  end
  assert_eq(epoch(new_dataloader(x, y, 2, 1, 4, false, 42)), all)
  first = epoch(new_dataloader(x, y, 2, 1, 4, true, 42))
  assert(first != all)
  assert_eq(first.sort, all)
  assert_eq(epoch(new_dataloader(x, y, 2, 1, 4, true, 42)), first)
  assert(epoch(new_dataloader(x, y, 2, 1, 4, true, 43)) != first)
end

test("TextLoader gives each text and the same one character later") do
  loader = new_text_loader("abcdefg", 3, 2, 7)
  batch = loader.next_batch
  assert_eq(batch.inputs.length, 6)
  assert_eq(batch.targets.length, 6)
  for i in 0...6
    assert_eq(batch.targets[i], batch.inputs[i] + 1)
    assert_eq(batch.inputs[i], batch.inputs[i / 3 * 3] + i % 3)
  end
end

test("save_arrays and load_arrays") do
  path = "#{getenv("TMPDIR") ?? "."}/zeus-train-#{(clock() * 1_000_000.0).to_i}.bin"
  save_arrays(path, [[1.25, -0.5, 3.0], [0.1]])
  let read: Float32[][] = [Array.new(3, 0), Array.new(1, 0)]
  load_arrays(path, read)
  let other: Float32[][] = [Array.new(3, 0)]
  assert_raises("has 16 bytes, and this model takes 12") do
    load_arrays(path, other)
  end
  File.delete(path)
  assert_eq(read[0], [1.25, -0.5, 3.0])
  assert_eq(read[1], [0.1])
end

test("the parts of a batch of texts") do
  loader = new_text_loader("a text that is long enough for this", 4, 6, 1)
  batch = loader.next_batch
  whole = batch.part(0, 1)
  assert_eq(whole.inputs, batch.inputs)
  assert_eq(whole.targets, batch.targets)
  one = batch.part(1, 4)
  assert_eq(one.batch_size, 2)
  assert_eq(one.inputs.slice(0, 4), batch.inputs.slice(4, 8))
  assert_eq(one.inputs.slice(4, 8), batch.inputs.slice(20, 24))
  assert_eq(one.targets.slice(0, 4), batch.targets.slice(4, 8))
  assert_eq(one.targets.slice(4, 8), batch.targets.slice(20, 24))
  assert_eq(batch.part(7, 8).batch_size, 0)
end
