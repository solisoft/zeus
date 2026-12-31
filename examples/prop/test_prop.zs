# Tests for property-based testing and shrinking in pure Zeus.
import "prop.zs"

pure def sort_is_idempotent(xs: Int[]) -> Bool
  once = xs.sort
  once.sort == once
end

pure def sort_preserves_length(xs: Int[]) -> Bool
  xs.sort.length == xs.length
end

pure def sort_is_ordered(xs: Int[]) -> Bool
  s = xs.sort
  for i in 1...s.length
    return false if s[i] < s[i - 1]
  end
  true
end

pure def reverse_twice(xs: Int[]) -> Bool
  xs.reverse.reverse == xs
end

test("passing properties hold across random inputs") do
  r1 = check_ints(120, 20, -100, 100, 1) { |xs| sort_is_idempotent(xs) }
  assert(r1.ok, r1.report)
  assert_eq(r1.trial, 120)
  assert_eq(r1.seed, 1)

  r2 = check_ints(120, 20, -100, 100, 2) { |xs| sort_preserves_length(xs) }
  assert(r2.ok, r2.report)

  r3 = check_ints(120, 20, -100, 100, 3) { |xs| sort_is_ordered(xs) }
  assert(r3.ok, r3.report)

  r4 = check_ints(120, 20, -100, 100, 4) { |xs| reverse_twice(xs) }
  assert(r4.ok, r4.report)

  r5 = check_text(120, 24, 5) { |s| s.bytes.to_s == s }
  assert(r5.ok, r5.report)
end

test("rng does not alternate predictably on small ranges") do
  rng = new_rng(42)
  prev = rng.int(0, 1)
  saw_repeat = false
  for _ in 0...50
    cur = rng.int(0, 1)
    saw_repeat = true if cur == prev
    prev = cur
  end
  assert(saw_repeat, "int(0, 1) should repeat consecutive values")
end

test("rng gives Float32 values all over [lo, hi]") do
  rng = new_rng(42)
  xs = rng.f32s(200, -1.0, 3.0)
  let quarters: Int[] = Array.new(4, 0)
  for x in xs
    assert(x >= -1 and x <= 3)
    quarters[[(x.to_f + 1.0).to_i, 3].min] += 1
  end
  for count in quarters
    assert(count > 20, "values are not spread: #{quarters}")
  end
end

test("a report has the trial, the seed and the value to find the failure again") do
  res = check_int(5, 1, 1000, 9) { |x| x < 1 }
  rng = new_rng(9)
  first = rng.int(1, 1000)
  assert(first > 1)
  assert_eq(res.trial, 0)
  assert_eq(res.report, "failed on trial 0 (seed 9): original=#{first}, shrunk=1")

  few = check_ints(5, 6, 1, 9, 4) { |xs| xs.length > 6 }
  rng = new_rng(4)
  assert_eq(few.report, "failed on trial 0 (seed 4): original=#{rng.ints(6, 1, 9)}, shrunk=[]")
end

test("shrink_int stays inside [lo, hi] and finds minimal failing integer") do
  res = check_int(100, -1000, 1000, 7) { |x| x < 42 }
  assert(not res.ok)
  assert_eq(res.seed, 7)
  assert(res.report.contains("shrunk=42"), res.report)

  pos = check_int(100, 1, 1000, 9) { |x| x < 0 }
  assert(not pos.ok)
  assert(pos.report.contains("shrunk=1"), pos.report)
end

test("shrink_ints finds shortest and smallest failing array and preserves original") do
  res = check_ints(100, 15, -50, 50, 11) { |xs| xs.sum < 20 }
  assert(not res.ok)
  assert(res.report.contains("shrunk=[20]"), res.report)

  # Even if the property mutates its input, original is unaffected.
  mut = check_ints(50, 5, 1, 10, 17) do |xs|
    if xs.length > 0
      xs[0] = 999
      false
    else
      true
    end
  end
  assert(not mut.ok)
  assert(not mut.report.contains("999"), mut.report)
  assert(mut.report.contains("shrunk=[1]"), mut.report)
end

test("throwing property is reported and shrunk") do
  res = check_ints(50, 6, 0, 10, 3) do |xs|
    x = xs[0]
    x >= 0
  end
  assert(not res.ok)
  assert(res.report.contains("shrunk=[], error=index 0 is out of bounds"), res.report)
end

test("shrink_text simplifies failing strings") do
  res = check_text(100, 16, 13) { |s| s.length < 3 }
  assert(not res.ok)
  assert(res.report.contains("shrunk=\"aaa\""), res.report)
end

test("check_f32s varies values and shrinks inside [lo, hi]") do
  res = check_f32s(100, 3, 1.0, 9.0, 5) { |xs| xs[0] < 0.0 }
  assert(not res.ok)
  assert(res.report.contains("shrunk=[1, 1, 1]"), res.report)
end
