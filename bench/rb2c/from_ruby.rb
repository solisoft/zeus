# frozen_string_literal: true

# ruby from_ruby.rb LIBRARY APP CASE ROUNDS: the program `bench/app.rb` of rb2c,
# where the methods of `Work` call a library of Zeus.
require_relative "../../ruby/lib/zeus"

library = Zeus.load(ARGV.shift)
app = ARGV.shift
require File.join(File.dirname(app), "work")

Work.define_singleton_method(:primes) { |piece| library.primes(piece) }
Work.define_singleton_method(:mandel) { |piece| library.mandel(piece) }
Work.define_singleton_method(:fib) { |number| library.fib(number) }
Work.define_singleton_method(:loudness) { |samples| library.loudness(samples) }
# One call for both, so that the text crosses only once.
Work.define_singleton_method(:mask) { |text| text }
Work.define_singleton_method(:crc) { |text| library.bytes(text) }
Work.define_singleton_method(:report) { |piece| library.report(ORDERS, piece) }

load app
