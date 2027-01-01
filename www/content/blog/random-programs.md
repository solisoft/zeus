# Programs written at random, to find our own bugs

On the morning of December 30, a program that nobody had written printed `index -1 is out of bounds (length 8)`. The same program in C said that the length was 40. One of the two was wrong.

It was the C. We will come back to it.

Zeus is a compiler, and the worst thing that a compiler can do is to give a wrong answer without a word. We write tests against that, and a test only looks where its author thought of looking. So every night a program writes others, tens of thousands of them, and compares what they print with something that is not our compiler. This post says how, what it found in its first three nights, and what happens when we break the compiler on purpose.

## Who knows the right answer?

To write a program at random is the easy part. The question is what it should print, since nobody has ever seen it before. We have four ways to know:

- **Ask another language.** The generator writes the same program twice, in Zeus and in C, or in [Soli](https://github.com/solisoft/soli_lang), whose syntax is the same. Python gives the answers for numbers, errors and JSON.
- **Ask the simple way.** A loop on eight cores has to print what it prints on one. An optimised program has to do what the plain one does, and a loop on the graphics card what it does on the processor.
- **Ask a watcher.** AddressSanitizer sees every use of memory that was given back.
- **Ask for an answer, whatever it is.** When a file has a piece missing, no output is right. But the compiler has to report an error and not stop dead.

There are [seventeen kinds](/docs/internals#random-programs) of such programs, in 4,800 lines of Python. Here is a short one in the style of the kind that looks for `nil`. Like all of them it makes no sense, which is the point:

```zeus
def maybe(n: Int) -> Int?
  return nil if n % 3 == 0

  n
end

n = 1
let y: Int? = 2
let z: Int? = maybe(4)
for i in 0..2
  n += 1
  print(y ?? -1)
  if not (n % 2 == 1)
    y = z ?? 1
    next if not (y.nil?)
  else
    y = nil
  end
  z = maybe(n)
end
print(y ?? -1, z ?? -1, n)
```

Most programs that one writes blindly are refused. This kind makes a use of that. It asks the compiler for its errors, which can only say that a value may be `nil`, takes out the lines that they name, and runs what is left in Zeus and in Soli. In Soli, using `nil` stops the program. So if the compiler let one pass, the two do not print the same.

## Three nights, three red lights

Three nights have run so far, and all three ended with a failure. Together they compared 173,539 programs, sent 645,133 damaged files to the compiler, and read 132,023 programs with the grammar of our [specification](/docs/specification).

**The first night, the C was wrong.** That program had a `map` whose block adds elements to the array that it goes through. The C visited the new elements too. Our specification says that `map` stops at those that were there when it began, and Zeus did that. The generator had a bug, and not the compiler.

The same night, the grammar was wrong: it allowed `return if x`, with an `if` as the value to return. The compiler reads this as a `return` on a condition, as we wanted, and the page said something else.

**The second night found a real one.** One program out of 43,293 had a named argument in a place that takes none. The compiler stopped reading there, and then complained that a block further up had no `end`. The error was real and the message was about something else, which sends you looking in the wrong place. The third night found four more like it, and it was repaired that evening.

<!-- figure needle -->

**And the red light hid something.** The check of the grammar comes first in its job, so its failure stopped the four kinds that follow, among them the one for `nil`. They have not run at night yet. We ran them by hand for this post: 3,988 programs, and no difference.

So, in three nights: a bug in the test, a bug in the documentation, and a wrong message. No program printed a wrong answer. We would like to believe that there is none to find, and there is a way to check if our net has holes.

## Ten broken compilers

We changed one line of the compiler, in ten places, always a mistake that one could make: a `<=` in place of a `<`, a first turn that nobody checks, a size in elements that should be in bytes. We chose the ten lines before the first run, and kept them all. Then each of these compilers went through the tests that we wrote by hand, and through random programs for one minute, or until one of them differed. We did that three times, with other programs.

<!-- figure broken -->

**Our own tests noticed five of the ten.** The random programs noticed six. Four went through both, without a word.

Only one was for the random programs alone: a compiler that believes that a difference is never below 0. It wrote at index -3 of an array, over the place that holds its length, and an array of 16 elements printed seven. One search out of three came across it.

The four that nothing noticed say where our net has holes:

- **Equal elements change places.** `sort_by` has to keep their order. Our programs sort numbers, and when two equal numbers change places, nobody can see it.
- **One character is written otherwise.** `"\u{f}".inspect` gave `"\u{0f}"`. The programs that we compare with Python know one character of that sort, number 1. The mistake was in number 15.
- **A size in elements, not in bytes.** A parallel loop refuses two arrays that share memory. Two arrays that share a part of it come from another language, such as two views of one array in Python, and no random program calls Zeus from there. We had a test for this by hand, with the two arrays in one order. The mistake was in the other.
- **A short `if` misses an overflow.** `n += big * 3 if go` added a wrong number where the program has to stop. We gave this one three longer searches as well. In all, 49,728 programs did not show it.

Those longer searches did stop once, on `x.pow(-1)`, which gave `-2.0000000000000004` with optimisation and `-2` without. The sound compiler does the same, and the specification says that the last digits of `pow` are not certain. Once more, the test was wrong.

One minute for all the kinds together is short: at night each of them has ten. But no night would have found the first three. Each of the five that our own tests let through now has a test that stops it.

## What it does not find

**What never comes up.** The generators write short programs. A compiler that never finished on a program of more than 5,000 lines with a function called `main` went through all of them. We met it when we wrote a real one that long.

**What is right and slow.** All our comparisons look at the answer. While we measured for [another post](/blog/faster-than-ollama), two calls on one line, in place of two lines, made a model write thirty times more slowly. Every token was right.

**What is wrong on both sides.** Soli and Zeus have the same author. If we misunderstood something, both may agree on it. That is why C and Python are there. And when we compare Zeus with Zeus, with and without optimisation, the two share the same `sort`, right or wrong.

## Four things that we would do again

**Number everything.** A program is made from a number, and the same number makes it again. A failure is one command: `python3 tests/random/run.py programs --seed 283260282`.

**Keep a few in the tests.** Eight programs of each kind, always the same ones, run with every `cargo test`. New ones run at night, so that nobody has a red light for a bug that was there before.

**Look at the test first.** When two programs disagree, either one can be wrong. The first night it was ours, and it looked exactly like a bug in the compiler.

**Break it on purpose.** A test that has never failed says nothing. Each kind had to notice a broken compiler before it came in.

## Try it

From a copy of the [repository](https://github.com/solisoft/zeus), with Python, Clang and Soli:

```bash
cargo build --release
python3 tests/random/run.py --seconds 20    # every kind, others each time
python3 bench/broken.py /tmp/broken         # the ten broken compilers
```

If a program differs, it is kept with the command that makes it again. [Tell us](https://github.com/solisoft/zeus/issues): that is the best bug report that we can get.
