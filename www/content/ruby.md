# Calling Zeus from Ruby

`Zeus.load` opens a native library and makes each exported function a Ruby method. The library describes its own arguments and results. The [Ruby binding](https://github.com/solisoft/zeus/tree/main/ruby) reads that description through Fiddle.

## Try it

Use Ruby 3.1 or later with the `fiddle` and `json` gems. From the repository root on Linux, build the [statistics example](https://github.com/solisoft/zeus/blob/main/examples/stats.zs) and start Ruby with the binding on its load path.

```bash
zeus build examples/stats.zs --lib -o libstats.so
irb -I ruby/lib
```

```ruby
require "zeus"

stats = Zeus.load("./libstats.so")
out = [0.0, 0.0]
stats.summary([2, 4, 4, 4, 5, 5, 7, 9], out)
p out
puts stats.shout("Ruby", 2)
```

```output
[5.0, 2.0]
RUBYRUBY!
```

Use the library filename for your platform, usually `libstats.dylib` on macOS and `libstats.dll` on Windows. Opening a library executes native code. Only load trusted files.

## Counting bytes

How many times does each byte occur in 8 MiB of data? Start with all 256 byte values in order and repeat them 32,768 times. The expected count for every value is exactly 32,768.

Using the same `stats` library as above, compare a Ruby loop with one call to [the Zeus histogram function](https://github.com/solisoft/zeus/blob/main/examples/stats.zs).

```ruby
require "zeus"

stats = Zeus.load("./libstats.so")
data = (0..255).to_a.pack("C*") * 32_768

ruby_counts = Array.new(256, 0)
data.each_byte { |byte| ruby_counts[byte] += 1 }

zeus_counts = Array.new(256, 0)
stats.histogram(data, zeus_counts)

p zeus_counts == ruby_counts
p zeus_counts.values_at(0, 65, 255)
```

```output
true
[32768, 32768, 32768]
```

With Ruby 4.0.10 and YJIT enabled, the Ruby loop took **208.41 ms** and the call to Zeus took **2.75 ms**, including the copies. With just 1 KiB of input, Ruby finished first. Pass the whole string in one call so the work can outweigh the cost of crossing into native code.

See [timings for three input sizes and how to repeat them](/docs/performance#calling-from-ruby).

## Install the gem locally

For a project outside this repository, build and install the gem from source.

```bash
cd ruby
gem build zeus-lang.gemspec
gem install ./zeus-lang-0.1.0.gem
```

In a Bundler project you can also use `gem "zeus-lang", path: "../zeus/ruby", require: "zeus"` with the path to your checkout. The gem loads an already compiled library. Only the machine that builds the library needs Zeus and Clang.

## Values and arrays

| Zeus | Ruby argument | Ruby result |
| --- | --- | --- |
| `Int`, `Int32`, `Int16`, `Int8`, `Byte` | `Integer` in range | `Integer` |
| `Float`, `Float32` | `Float` or `Integer` | `Float` |
| `Bool` | `true` or `false` | `true` or `false` |
| `String` | text convertible to UTF-8 | UTF-8 string |
| `Byte[]` | binary string or array of bytes | binary string |
| Other numeric arrays and `Bool[]` | `Array` of the corresponding values | new `Array` |
| No return value | | `nil` |

The binding copies arrays into native buffers for each call. If the function writes to an array, Ruby receives the changed elements in the original object. Give it a mutable array with room for the output. Passing the same array twice shares one buffer, so a write through one argument is visible through the other. Frozen inputs work for read-only arguments.

A million floats take about 18 ms to copy and check. An array that mixes floats and integers takes twice as long. A binary string for a `Byte[]` needs no conversion.

## When a call fails

A bad argument raises a Ruby exception such as `TypeError` or `RangeError`. A failure in Zeus raises `Zeus::Error` with its source location. Writes before the failure remain visible.

```ruby
require "zeus"

stats = Zeus.load("./libstats.so")
out = [0.0]
begin
  stats.summary([1, 3], out)
rescue Zeus::Error => error
  warn error.message
  p out
end
```

The warning names the failed index. The first element already holds the mean.

```output
[2.0]
```
