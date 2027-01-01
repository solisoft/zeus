# frozen_string_literal: true

# zeus build examples/stats.zs --lib -o libstats.so
# ruby bench/histogram.rb ./libstats.so, with the gem of `ruby` installed
require "zeus"

stats = Zeus.load(ARGV.fetch(0))
methods = {
  "Ruby" => lambda do |data, counts|
    data.each_byte { |byte| counts[byte] += 1 }
  end,
  "Ruby + Zeus" => stats.method(:histogram)
}

puts RUBY_DESCRIPTION
puts "YJIT: #{defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? 'on' : 'off'}"
pattern = (0..255).to_a.pack("C*")
[1024, 1024**2, 8 * 1024**2].each do |size|
  data = (pattern * (size / 256)).freeze
  expected = Array.new(256, size / 256)
  samples = methods.transform_values { [] }
  # Warm up both implementations, then alternate which goes first.
  12.times do |round|
    methods.keys.rotate(round).each do |name|
      histogram = methods.fetch(name)
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
      counts = Array.new(256, 0)
      histogram.call(data, counts)
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - start
      raise "wrong histogram for #{name}" unless counts == expected

      samples[name] << elapsed / 1e6 if round >= 2
    end
  end
  puts "#{size} bytes, #{expected.first} occurrences per byte"
  samples.each do |name, times|
    median = times.sort[4, 2].sum / 2
    puts format("  %-12s %9.3f ms median (%.3f to %.3f ms)", name, median, times.min, times.max)
  end
end
