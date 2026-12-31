# Tests for coordinator-side Int8 delta validation and Byzantine-resilient aggregation.
import "collab.zs"

test("decode_delta_checked round-trips, clips norm, and rejects bad messages") do
  let base: Float32[] = [0.0, 0.0, 0.0, 0.0]
  let local: Float32[] = [0.2, -0.4, 0.1, 0.3]
  dec = decode_delta_checked(encode_delta(base, local), 4, 5.0)
  assert(dec != nil)
  vals = dec ?? []
  for i in 0...4
    assert((vals[i].to_f - local[i].to_f).abs < 0.01)
  end

  # Attacker crafts its own huge Q8Delta bypassing encode_delta: coordinator still clips.
  let evil_q: Int8[] = [127, 0, 0, 0]
  clipped = decode_delta_checked(Q8Delta.new(scale: 100.0, values: evil_q), 4, 1.5)
  assert(clipped != nil)
  cvals = clipped ?? []
  assert((cvals[0].to_f - 1.5).abs < 0.02)

  # Wrong length, NaN scale, infinite scale, and negative scale are rejected.
  assert(decode_delta_checked(Q8Delta.new(scale: 1.0, values: [1, 2]), 4, 1.5) == nil)
  assert(decode_delta_checked(Q8Delta.new(scale: (0.0 / 0.0).to_f32, values: evil_q), 4, 1.5) == nil)
  assert(decode_delta_checked(Q8Delta.new(scale: (1.0 / 0.0).to_f32, values: evil_q), 4, 1.5) == nil)
  assert(decode_delta_checked(Q8Delta.new(scale: -1.0, values: evil_q), 4, 1.5) == nil)

  # A contributor whose training went wrong is refused too, not read as "no change".
  for odd in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0]
    let lost: Float32[] = [0.2, odd.to_f32, 0.1, 0.3]
    assert(decode_delta_checked(encode_delta(base, lost), 4, 1.5) == nil, "#{odd} was accepted")
  end

  # Zero delta stays exactly zero.
  zero = decode_delta_checked(encode_delta(base, base), 4, 1.5)
  assert_eq(zero ?? [1.0], base)
end

test("trimmed_mean_deltas ignores poisoned outlier") do
  let d0: Float32[] = [1.0, 2.0]
  let d1: Float32[] = [1.1, 1.9]
  let d2: Float32[] = [0.9, 2.1]
  let d3: Float32[] = [1.0, 2.0]
  let evil: Float32[] = [1000.0, -1000.0]
  agg = trimmed_mean_deltas([d0, d1, d2, d3, evil], 1)
  assert((agg[0].to_f - 1.0).abs < 0.05)
  assert((agg[1].to_f - 2.0).abs < 0.05)
end

test("collaborative training resists an attacker crafting its own Q8Delta") do
  naive = run_simulation(false)
  robust = run_simulation(true)
  assert(robust < 0.05, "robust loss should converge, got #{robust}")
  assert(naive > robust * 5.0, "naive mean should be degraded by attacker")
end

test("accepts_delta rejects regressions and NaN") do
  assert(accepts_delta(2.0, 1.8, 0.2))
  assert(accepts_delta(2.0, 2.2, 0.2))
  assert(not accepts_delta(2.0, 2.5, 0.2))
  assert(not accepts_delta(2.0, 0.0 / 0.0, 0.2))
end
