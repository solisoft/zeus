# Why our machine code was slower than Ruby

Take an array of 131,072 floats in Ruby and add them up. `xs.sum` needs 1.2 ms. We have a function in machine code that does it in 0.01. We called it from Ruby, and waited 2.2 ms.

We make [Zeus](/), a language that compiles to machine code and that [Ruby can call](/docs/ruby). The first version of this post explained this loss, and told you when not to call us. Before it went out, we repaired the cause. The same call now takes 0.34 ms, and the function has not changed.

<!-- figure crossing -->

This post says where the time went, what we changed, and when a call still does not pay.

## Where the time went

A Ruby array does not hold its floats as a processor wants them. Each one is a Ruby value, which says its own type, and the array could hold a text at the next place. Machine code wants 8 bytes for each number, one after the other, and nothing else. So somebody has to make a copy, and look at every element, because a text among the numbers has to be an exception and not a wrong total.

Our binding was written in Ruby, with [Fiddle](https://github.com/ruby/fiddle), which comes with Ruby and calls any library. A loop in Ruby over all the elements would have been slow, so it used `pack`, which is in C. But `pack` is too kind. Give it 1.5 for an integer and it writes 1. To be sure that nothing was lost, the binding read its copy back and compared it with your array:

| For each float | Time |
|---|---:|
| `pack` writes its 8 bytes | 10.5 ns |
| `unpack` makes a Ruby number of them again | 7.9 ns |
| `eql?` compares the two | 2.2 ns |
| Zeus adds it | 0.07 ns |

That is some 20 ns to hand over a number, and less than a tenth of one to use it. Ruby adds it in some 9 without going anywhere. The array was made twice, and the addition was lost in the noise.

Each step was a good idea. Together they cost far more than the addition that they were for. Our documentation told you to send a lot of work in one call, so that it outweighs the way there. That is still good advice, but the way was much too long.

## One loop in C

The gem now has [an extension in C](https://github.com/solisoft/zeus/blob/main/ruby/ext/zeus/native.c), of some 400 lines. It goes through the array once. It looks at the type of each element, and writes its 8 bytes or raises the exception.

| What crosses | Zeus 1.4.1 | Now |
|---|---:|---:|
| A call with one number | 2.1 µs | 0.14 µs |
| Each float of a large array | 22 ns | 2.5 ns |
| 256 counters, there and back | 19 µs | 0.6 µs |
| A binary string of 128 KiB | 5.8 µs | 0.12 µs |

**The call** lost its little objects. For one number, the old way asked for memory twice, packed a line of bytes for the arguments and unpacked another for the result. The new one keeps all this on the stack.

**The string** is not copied any more. Its bytes are already what machine code wants, so Zeus reads them where they are. That is why 128 KiB take as long as one byte. If the function writes in the string, Ruby locks it during the call, and another thread that touches it gets an exception.

Without a C compiler, the gem still works through Fiddle, at the old price.

## What pays now

| One call to Zeus | Paid from | Pays from | With the most |
|---|---:|---:|---:|
| Add floats | never | 16 floats | 3.6 times as fast |
| Count how often each byte occurs | 670 bytes | 27 bytes | 83 times as fast |
| The gravity between points, each with all the others | 17 points | 3 points | 15 times as fast |
| The longest [Collatz](https://en.wikipedia.org/wiki/Collatz_conjecture) chain up to a number | 33 | 4 | 5 times as fast |

The last column has 131,072 floats or bytes, 1,024 points, and the numbers up to 4,096.

Look at the two that did not gain at the end. With 1,024 points, 2,048 numbers cross and the function computes 523,776 distances. The way there was already nothing next to that, and a cheaper way is still nothing. A faster call helps small work. Large work never needed it.

```zeus from bench/crossing.zs
export def energy(xs: Float[], ys: Float[]) -> Float
  sum = 0.0
  for i in 0...xs.length
    for j in i + 1...xs.length
      dx = xs[i] - xs[j]
      dy = ys[i] - ys[j]
      sum -= 1.0 / (dx * dx + dy * dy + 0.01).sqrt
    end
  end
  sum
end
```

## The question to ask first

Our call is cheaper, and not free. So before you write any native code, for Zeus or for something else, time the Ruby that you have. Then count the numbers that would cross:

```ruby
def could_help?(seconds, numbers)
  seconds > 0.14e-6 + 2.5e-9 * numbers
end

p could_help?(62e-9, 4)
p could_help?(0.0012, 131_072)
```

```output
false
true
```

The first line is `xs.sum` with 4 floats. No machine code can help there, not even one that takes no time at all. When the answer is yes, the difference is the most that you can win.

The two figures are those of our gem with Ruby 4.0.10, on a Ryzen 7 255. Another binding has other figures, and the same shape: something for the call, and something for each thing that crosses.

And turn on YJIT before all this, which costs one option. It makes the loops of this post 1.5 to 5 times as fast without native code.

## Three ways to pay less

**Go once.** The Collatz function takes the first and the last number. Called once for 1 to 4,096, it takes 0.28 ms, where Ruby takes 1.4. Called once for each number, the same function takes 0.84 ms. And up to 128, one call for each number is slower than Ruby.

So move the loop to the other side, not only what is inside it. It is an easy mistake to make: a profiler shows one slow function, that function becomes native, and the loop that calls it stays in Ruby.

**Hand over bytes.** Numbers that come from a file, a socket or `pack` are a string already. Ask for a `Byte[]` and read the numbers there:

```zeus from bench/crossing.zs
export def total_packed(data: Byte[]) -> Float
  Float.from_bytes(data).sum
end
```

**Leave them there.** When many calls need the same numbers, give them once. With [`keep`](/docs/memory#what-a-library-keeps), a library holds them from one call to the next, and only the question crosses.

Here is what these two change for 4,096 floats:

| | Time |
|---|---:|
| `xs.sum` in Ruby | 38 µs |
| The same sum as an extension in C | 11 µs |
| Zeus, from a Ruby array | 11 µs |
| Zeus, from a binary string | 0.79 µs |
| Zeus, from what it has kept | 0.37 µs |

The second and the third line are the same, and that is the floor. That extension reads the Ruby array where it is, without a copy. It still has to read each Ruby value, as we do, and next to that neither our copy nor the addition counts. To go below it, do not start from a Ruby array.

With few numbers, the extension in C stays ahead. For 16 floats it takes 0.06 µs, and a call to Zeus 0.16, as long as Ruby alone. A call that does nothing takes 0.04 µs there and 0.14 here, because ours lets the other threads of Ruby run in the meantime. So if your function does one small thing and Ruby calls it a million times, write it in C, or leave it in Ruby.

## Try it

From a copy of the [repository](https://github.com/solisoft/zeus), with Ruby and a C compiler:

```bash
zeus build bench/crossing.zs --lib -o libcrossing.so
# The old way, as long as the gem is not installed.
ruby --yjit -I ruby/lib bench/crossing.rb ./libcrossing.so
# The new one.
(cd ruby && gem build zeus-lang.gemspec && gem install ./zeus-lang-0.2.0.gem)
ruby --yjit bench/crossing.rb ./libcrossing.so
```

Each run takes some 15 seconds, checks that both sides give the same answer, and prints the numbers of this post for your machine. We took the median of three. The crossing points will be elsewhere on yours, so run it before you trust our figures.
