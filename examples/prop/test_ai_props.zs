# Property-based invariants for `examples/train/tensor.zs` and `examples/train/collab/collab.zs`.
import "../train/collab/collab.zs"
import "../train/tensor.zs"
import "prop.zs"

pure def softmax_rows_valid(xs: Float32[]) -> Bool
  arena
    copy = xs.slice(0, xs.length)
    t = new_tape()
    y = t.softmax_rows(t.value(3, 4, copy))
    d = t.nodes[y].data
    for r in 0...3
      total = 0.0
      for c in 0...4
        v = d[r * 4 + c].to_f
        return false if v < 0.0 or v > 1.0 or v != v
        total += v
      end
      return false if (total - 1.0).abs > 0.0001
      # Two probabilities have the ratio exp(x - y) of their logits.
      best = 0
      for c in 1...4
        best = c if copy[r * 4 + c] > copy[r * 4 + best]
      end
      for c in 0...4
        ratio = Math.exp(copy[r * 4 + c] - copy[r * 4 + best]).to_f
        return false if (d[r * 4 + c].to_f - d[r * 4 + best].to_f * ratio).abs > 0.0001
      end
    end
  end
  true
end

pure def transpose_exact(xs: Float32[]) -> Bool
  arena
    copy = xs.slice(0, xs.length)
    t = new_tape()
    x = t.value(3, 4, copy)
    tr = t.transpose(x)
    td = t.nodes[tr].data
    for r in 0...3
      for c in 0...4
        return false if td[c * 3 + r] != copy[r * 4 + c]
      end
    end
    y = t.transpose(tr)
    return t.nodes[y].data == copy
  end
end

pure def rmsnorm_unit_rms(xs: Float32[]) -> Bool
  arena
    copy = xs.slice(0, xs.length)
    t = new_tape()
    y = t.rmsnorm(t.value(3, 4, copy), 0.00001)
    d = t.nodes[y].data
    for r in 0...3
      in_sq = 0.0
      out_sq = 0.0
      for c in 0...4
        vi = copy[r * 4 + c].to_f
        vo = d[r * 4 + c].to_f
        return false if vo != vo
        in_sq += vi * vi
        out_sq += vo * vo
      end
      out_ms = out_sq / 4.0
      return false if out_ms > 1.001
      return false if in_sq / 4.0 > 0.1 and out_ms < 0.99
    end
  end
  true
end

pure def tanh_stays_bounded(xs: Float32[]) -> Bool
  arena
    t = new_tape()
    y = t.tanh_op(t.value(3, 4, xs.slice(0, xs.length)))
    for v in t.nodes[y].data
      f = v.to_f
      return false if f < -1.0 or f > 1.0 or f != f
    end
  end
  true
end

pure def q8_delta_respects_norm_cap(xs: Float32[]) -> Bool
  let base: Float32[] = Array.new(xs.length, 0)
  max_norm = 1.5
  enc = encode_delta(base, xs)
  dec = decode_delta_checked(enc, xs.length, max_norm)
  return false if dec == nil

  sq = 0.0
  for v in dec
    f = v.to_f
    return false if f != f
    sq += f * f
  end
  sq.sqrt <= max_norm + 0.05
end

pure def trimmed_mean_ignores_extreme_outlier(xs: Float32[]) -> Bool
  copy = xs.slice(0, xs.length)
  let evil: Float32[] = Array.new(copy.length, 10000.0)
  let neg: Float32[] = Array.new(copy.length, -10000.0)
  agg = trimmed_mean_deltas([neg, copy, copy, copy, evil], 1)
  for i in 0...copy.length
    return false if (agg[i].to_f - copy[i].to_f).abs > 0.001
  end
  true
end

test("softmax_rows gives the right probabilities, even for huge logits") do
  r = check_f32s(150, 12, -500.0, 500.0, 1) { |xs| softmax_rows_valid(xs) }
  assert(r.ok, r.report)

  small = check_f32s(150, 12, -3.0, 3.0, 7) { |xs| softmax_rows_valid(xs) }
  assert(small.ok, small.report)
end

test("transpose moves every element and is an involution") do
  r = check_f32s(100, 12, -100.0, 100.0, 2) { |xs| transpose_exact(xs) }
  assert(r.ok, r.report)
end

test("rmsnorm produces unit RMS for non-zero rows and stays finite") do
  r = check_f32s(150, 12, -1000.0, 1000.0, 3) { |xs| rmsnorm_unit_rms(xs) }
  assert(r.ok, r.report)
end

test("tanh_op stays in [-1, 1] without NaN even for huge inputs") do
  r = check_f32s(150, 12, -1000.0, 1000.0, 4) { |xs| tanh_stays_bounded(xs) }
  assert(r.ok, r.report)
end

test("coordinator norm cap and trimmed mean resist outliers") do
  r1 = check_f32s(150, 12, -100.0, 100.0, 5) { |xs| q8_delta_respects_norm_cap(xs) }
  assert(r1.ok, r1.report)

  r2 = check_f32s(100, 12, -100.0, 100.0, 6) { |xs| trimmed_mean_ignores_extreme_outlier(xs) }
  assert(r2.ok, r2.report)
end
