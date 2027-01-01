# frozen_string_literal: true

require "minitest/autorun"
$LOAD_PATH.push(File.join(__dir__, "lib"))
require "zeus"

class ZeusTest < Minitest::Test
  FOLDER = ARGV.shift
  EXT = case RUBY_PLATFORM
        when /darwin/ then ".dylib"
        when /mingw|mswin/ then ".dll"
        else ".so"
        end

  def library(name)
    Zeus.load(File.join(FOLDER, "lib#{name}#{EXT}"))
  end

  # The same tests run with the extension, then with Fiddle.
  def test_takes_the_expected_way
    native = library("stats").class.name == "Zeus::Native"
    assert_equal ENV.fetch("ZEUS_NATIVE") == "yes", native if ENV.key?("ZEUS_NATIVE")
  end

  def test_summary
    stats = library("stats")
    out = [0, 0]
    assert stats.summary([2, 4, 4, 4, 5, 5, 7, 9].freeze, out)
    assert_equal [5.0, 2.0], out
    refute stats.summary([], out)
    assert_raises(FrozenError) { stats.summary([1], out.freeze) }
  end

  def test_scalar_values_and_text
    stats = library("stats")
    assert_equal "ZOé\0ZOé\0!", stats.shout("Zoé\0", 2)
    assert_equal "!", stats.shout("", 0)
    assert_equal -(2**63), stats.checked_div(-(2**63), 1)
    assert_equal 255, stats.flip(true, 0)
    assert_equal 7, stats.flip(false, 7)
    assert_raises(RangeError) { stats.flip(false, 256) }
    assert_raises(RangeError) { stats.checked_div(2**63, 1) }
    assert_raises(TypeError) { stats.flip(1, 0) }
    assert_raises(ArgumentError) { stats.shout("oops") }
    assert_raises(NoMethodError) { stats.absent }
    assert_raises(LoadError) { library("absent") }
  end

  def test_results_are_independent
    results = library("results")
    assert_equal [], results.squares(0)
    assert_equal [0, 1, 4, 9], results.squares(4)
    assert_equal [false, true], results.positive([-1, 1])
    assert_equal [0.5, 1.5], results.halves([1, 3])
    assert_equal [1.5], results.singles([1.5])
    assert_equal "é\0".b, results.letters("é\0")
    input = [2, 3]
    copy = results.same(input)
    assert_equal [7, 3], input
    copy.clear
    assert_equal [7, 3], input
  end

  def test_shared_arguments
    bridge = library("bridge")
    assert bridge.ready
    flags = [false]
    assert bridge.observe(flags, flags)
    assert_equal [true], flags
    refute bridge.observe([false], [false])
  end

  def test_bytes
    counts = Array.new(256, 0)
    assert_nil library("stats").histogram("\xff\0\xff".b, counts)
    assert_equal [1, 2], counts.values_at(0, 255)
    pixels = library("pixels")
    bytes = "\xff\0\0\x80".b
    pixels.gray(bytes)
    assert_equal [76, 76, 76, 128], bytes.bytes
    array = [255, 0, 0, 128]
    pixels.gray(array)
    assert_equal bytes.bytes, array
    assert_raises(RangeError) { pixels.gray([-1]) }
  end

  def test_compact_numbers
    compact = library("compact")
    assert_equal(-1_002_003, compact.add(-1, -2, -3))
    assert_equal(-128, compact.low(-128))
    assert_equal(-32768, compact.middle(-32768))
    assert_equal(-100_000, compact.high(-100_000))
    assert_equal [0, -100_000], compact.places(2)
    assert_equal [-2, 4], compact.quantized([-1, 2], 2.0)
    xs = [-7, 3]
    compact.move(xs, 2)
    assert_equal [-5, 5], xs
    assert_raises(RangeError) { compact.move([32768], 1) }
    singles = library("singles")
    assert_equal 1.25, singles.half(2.5)
    assert_equal 6.0, singles.scale(xs = [1.0, 2.0], 2.0)
    assert_equal [2.0, 4.0], xs
  end

  def test_arrays_of_every_length
    compact = library("compact")
    results = library("results")
    [0, 1, 3, 255, 256, 257, 1023, 1024, 1025, 5000].each do |n|
      xs = Array.new(n) { |i| i % 300 }
      twice = xs.dup
      compact.move(xs, 7)
      assert_equal twice.map { |x| x + 7 }, xs
      assert_equal twice.map { |x| x / 2.0 }, results.halves(twice)
      assert_equal twice.map { |x| x.positive? }, results.positive(twice)
      bytes = Random.bytes(n * 4).freeze
      changed = bytes.dup
      library("pixels").gray(changed)
      assert_equal n * 4, changed.bytesize
      refute_same bytes, changed
      assert_equal bytes.bytes.each_slice(4).map(&:last), changed.bytes.each_slice(4).map(&:last)
    end
  end

  # A string shares its bytes with its copies until it changes.
  def test_writes_only_in_the_string_it_is_given
    pixels = library("pixels")
    long = ("\xff\0\0\x80".b * 100).freeze
    first = long.dup
    second = first.dup
    pixels.gray(first)
    assert_equal "LLL\x80".b * 100, first
    assert_equal "\xff\0\0\x80".b * 100, long
    assert_equal long, second
    first << "more"
    assert_equal 404, first.bytesize
  end

  def test_other_threads_run_during_a_call
    stats = library("stats")
    data = Random.bytes(40_000_000).freeze
    ticks = 0
    other = Thread.new { loop { ticks += 1; sleep 0.0005 } }
    threads = Array.new(2) { Thread.new { stats.histogram(data, counts = Array.new(256, 0)); counts.sum } }
    assert_equal [data.bytesize] * 2, threads.map(&:value)
    other.kill
    assert_operator ticks, :>, 3
  end

  # Ruby packs an array in one go, and would cut or round what does not fit.
  def test_arrays_refuse_what_single_values_refuse
    stats = library("stats")
    out = [0.0, 0.0]
    assert stats.summary([1, 2.5, -1, 0.5], out)
    assert_equal 0.75, out[0]
    assert stats.summary([2**70, 2**70], out)
    assert_equal 2.0**70, out[0]
    assert stats.summary([1.0, Float::NAN], out)
    assert out[0].nan?
    assert stats.summary([1, Float::INFINITY], out)
    assert_equal Float::INFINITY, out[0]
    [1r, Complex(1, 0), "1", nil, true, [1.0]].each do |wrong|
      error = assert_raises(TypeError) { stats.summary([1.0, wrong], out) }
      assert_equal "`xs` expected Float, got #{wrong.class}", error.message
    end
    whole = Object.new
    def whole.to_int = 1
    def whole.to_f = 1.0
    compact = library("compact")
    [1.5, 2.0, 1r, nil, "1", whole].each do |wrong|
      assert_raises(TypeError) { stats.histogram("".b, [0, wrong]) }
      assert_raises(TypeError) { compact.move([0, wrong], 1) }
    end
    assert_raises(RangeError) { stats.histogram("".b, [0, 2**63]) }
    assert_raises(RangeError) { compact.move([0, 2**64 + 1], 1) }
    counts = [-(2**63), 2**63 - 1]
    stats.histogram("".b, counts)
    assert_equal [-(2**63), 2**63 - 1], counts
    singles = library("singles")
    singles.scale(xs = [0.1, 3], 1.0)
    assert_equal [[0.1].pack("f").unpack1("f"), 3.0], xs
    assert_raises(TypeError) { singles.scale([0.1, 1r], 1.0) }
  end

  def test_error_preserves_writes_and_allows_next_call
    stats = library("stats")
    out = [0]
    error = assert_raises(Zeus::Error) { stats.summary([1, 3], out) }
    assert_match(/stats\.summary: .*out of bounds.*stats\.zs:17/, error.message)
    assert_equal [2.0], out
    assert_raises(Zeus::Error) { stats.checked_div(1, 0) }
    assert_equal 2, stats.checked_div(6, 3)
    assert_raises(TypeError) { stats.summary(["a"], out) }
  end
end
