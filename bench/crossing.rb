# frozen_string_literal: true

# When does a call to native code pay? Each function in Ruby, then in Zeus, for
# more and more things to work on.
#
#     zeus build bench/crossing.zs --lib -o libcrossing.so
#     ruby --yjit bench/crossing.rb ./libcrossing.so [name …]
#
# It needs the gem of `ruby`. `ruby -I ruby/lib` goes through Fiddle without it.
#
# `extension` compares with a C extension, when there is one next to the library:
#
#     clang -O2 -shared -fPIC $(ruby -rrbconfig -e 'puts %w[rubyhdrdir rubyarchhdrdir].map { "-I" + RbConfig::CONFIG[_1] }') \
#       bench/crossing.c -o crossing_ext.so
require "json"
require "zeus"

LIBRARY = File.expand_path(ARGV.shift)
NATIVE = Zeus.load(LIBRARY)
EXTENSION = File.join(File.dirname(LIBRARY), "crossing_ext.so")
require EXTENSION if File.exist?(EXTENSION)

module Plain
  module_function

  def total(xs)
    xs.sum
  end

  def total_by_hand(xs)
    sum = 0.0
    xs.each { |x| sum += x }
    sum
  end

  def histogram(data, counts)
    data.each_byte { |byte| counts[byte] += 1 }
  end

  def energy(xs, ys)
    sum = 0.0
    i = 0
    while i < xs.length
      j = i + 1
      while j < xs.length
        dx = xs[i] - xs[j]
        dy = ys[i] - ys[j]
        sum -= 1.0 / Math.sqrt(dx * dx + dy * dy + 0.01)
        j += 1
      end
      i += 1
    end
    sum
  end

  def longest(low, high)
    best = 0
    low.upto(high) do |n|
      steps = 0
      while n != 1
        n = n.even? ? n / 2 : n * 3 + 1
        steps += 1
      end
      best = steps if steps > best
    end
    best
  end
end

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# Nanoseconds for one call: the median of 15 samples, each of 2 ms or more.
def time(work)
  calls = 1
  loop do
    start = now
    calls.times { work.call }
    break if (took = now - start) > 0.002

    calls = took < 0.0002 ? calls * 10 : (calls * 0.0025 / took).ceil
  end
  (0...15).map { start = now; calls.times { work.call }; (now - start) / calls * 1e9 }.sort[7]
end

random = Random.new(1)
floats = ->(n) { Array.new(n) { random.rand } }
sizes = ->(from, to) { (0..40).map { |k| 2**k }.select { |n| n.between?(from, to) } }
close = ->(a, b) { a == b || a.is_a?(Float) && (a - b).abs <= 1e-9 * a.abs }

KINDS = {
  "sum" => [sizes[1, 2**17], ->(n) { xs = floats[n]; [-> { Plain.total(xs) }, -> { NATIVE.total(xs) }] }],
  "loop" => [sizes[1, 2**17], ->(n) { xs = floats[n]; [-> { Plain.total_by_hand(xs) }, -> { NATIVE.total(xs) }] }],
  "packed" => [sizes[1, 2**17], lambda do |n|
    xs = floats[n]
    data = xs.pack("d*").freeze
    [-> { Plain.total(xs) }, -> { NATIVE.total_packed(data) }]
  end],
  "kept" => [sizes[1, 2**17], lambda do |n|
    NATIVE.give(xs = floats[n])
    [-> { Plain.total(xs) }, -> { NATIVE.total_kept }]
  end],
  "extension" => [sizes[1, 2**17], ->(n) { xs = floats[n]; [-> { Plain.total(xs) }, -> { InC.total(xs) }] }],
  # As many calls as there are numbers, in place of one.
  "one by one" => [sizes[1, 2**12], lambda do |n|
    [-> { Plain.longest(1, n) }, -> { (1..n).map { |i| NATIVE.longest(i, i) }.max }]
  end],
  "histogram" => [sizes[1, 2**17], lambda do |n|
    data = random.bytes(n).freeze
    [-> { Plain.histogram(data, c = Array.new(256, 0)); c }, -> { NATIVE.histogram(data, c = Array.new(256, 0)); c }]
  end],
  "energy" => [sizes[1, 2**10], lambda do |n|
    xs = floats[n]
    ys = floats[n]
    [-> { Plain.energy(xs, ys) }, -> { NATIVE.energy(xs, ys) }]
  end],
  "longest" => [sizes[1, 2**12], ->(n) { [-> { Plain.longest(1, n) }, -> { NATIVE.longest(1, n) }] }]
}.freeze

warn RUBY_DESCRIPTION
wanted = ARGV.empty? ? KINDS.keys : ARGV.dup
wanted.delete("extension") unless defined?(InC)
puts format("%-10s %8s %14s %14s %8s", "", "size", "Ruby, ns", "Zeus, ns", "times")
if ARGV.empty?
  puts format("%-10s %8s %14s %14.0f", "a call", "", "", time(-> { NATIVE.nothing(1) }))
  puts format("%-10s %8s %14s %14.0f", "… in C", "", "", time(-> { InC.nothing(1) })) if defined?(InC)
  [1, 1024, 131_072].each do |n|
    xs = floats[n]
    puts format("%-10s %8d %14s %14.0f", "floats", n, "", time(-> { NATIVE.look(xs) }))
    data = random.bytes(n).freeze
    puts format("%-10s %8d %14s %14.0f", "bytes", n, "", time(-> { NATIVE.look_bytes(data) }))
  end
  counts = Array.new(256, 0)
  puts format("%-10s %8d %14s %14.0f", "counters", 256, "", time(-> { NATIVE.look_back(counts) }))
end
wanted.each do |name|
  sizes, make = KINDS.fetch(name)
  sizes.each do |n|
    ruby, zeus = make.call(n)
    a = ruby.call
    b = zeus.call
    raise "#{name}, #{n}: #{a} and #{b}" unless close[a, b]

    times = [time(ruby), time(zeus)]
    puts format("%-10s %8d %14.0f %14.0f %8.2f", name, n, *times, times[0] / times[1])
  end
end
