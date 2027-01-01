# No garbage collector, and nothing to annotate

This program makes a line of text three million times, cuts it into five words, and adds up the numbers among them:

```zeus from bench/memory/words.zs
total = 0
for i in 0...3000000
  arena
    line = "id #{i} qty #{i % 97} ok"
    for word in line.split(" ")
      total += word.to_i
    end
  end
end
print(total)
```

It frees nothing by hand, and no garbage collector does it behind its back. It holds 2 MB of memory at most. Take out the word `arena`, and it prints the same total and holds 506.

<!-- figure arena -->

That word is all you write. The compiler makes sure that nothing uses the memory afterwards, and asks for no other sign in the types or the functions. This post says how that works, what it costs, and when another language is the better choice.

## A pointer that goes back

An arena is a piece of memory and a pointer to where it is free. To allocate is to move the pointer. At the `end`, the pointer goes back to where it was, and everything made since is gone in one step, ten things or ten million. Nobody has to know what was there.

The next round writes in the same place, which the processor still has at hand. Here is the same work in other languages, each written as one writes it there:

| | Time | Memory at most |
|---|---:|---:|
| C, with `malloc` and `free` | 198 ms | 1.7 MB |
| Rust | 248 ms | 2.1 MB |
| Zeus | 280 ms | 2.2 MB |
| Zeus without the `arena` | 351 ms | 506 MB |
| Go | 579 ms | 8.0 MB |
| Ruby with YJIT | 1,658 ms | 14.9 MB |

C and Rust are faster on this one. What matters here is the last column, and that nothing in the program had to be freed or signed to get it. The arena also saves time: the same program without it takes a quarter longer, because the system has to hand out 506 MB along the way.

## What could go wrong

Memory that goes back can still have someone looking at it. In C, this is the mistake that turns into a crash or a hole in the security, often much later and somewhere else. Say that we also want the longest word of all:

```zeus E0301
longest = ""
for i in 0...3
  arena
    line = "id #{i} qty #{i % 97} ok"
    for word in line.split(" ")
      longest = word if word.bytesize > longest.bytesize
    end
  end
end
print(longest)
```

`word` is a part of `line`, without a copy. When the arena ends, `longest` would show a text that is no longer there. So this does not compile:

```error
error[E0301]: this value is freed when its `arena` ends, and `longest` outlives it
 --> main.zs:6:17
  |
6 |       longest = word if word.bytesize > longest.bytesize
  |                 ^^^^
  = help: create the value before the `arena` block, or declare `longest` inside it
```

What must stay has to be copied, and you say where:

```zeus run
let longest: String[] = [""]
for i in 8...11
  arena
    line = "id #{i} qty #{i * i} ok"
    for word in line.split(" ")
      next if word.bytesize <= longest[0].bytesize

      longest.clear
      longest.push_copy(word)
    end
  end
end
print(longest[0])
```

```output
qty
```

## How it knows

Rust also refuses this mistake, without a garbage collector either. It sometimes needs your help. Its book explains lifetimes with a function that gives the longer of two texts, and its first line is `fn longest<'a>(x: &'a str, y: &'a str) -> &'a str`. The three `'a` after the name say that the result lives no longer than either argument. Here is the same function in Zeus:

```zeus run
def longest(x: String, y: String) -> String
  return x if x.bytesize > y.bytesize

  y
end

print(longest("thunder", "rain"))
```

```output
thunder
```

There is nothing to say, because Zeus asks a simpler question. Rust follows each reference. Zeus counts how many arenas are open around a line, and keeps two of these counts for each value: one for the memory that it may point into and that ends first, and one for the array that it may reach and that ends last. A value may only go where things end no later than its own memory. That is one comparison of two whole numbers, and the message above is what it says when it fails.

For a call, the compiler supposes the worst: what comes back may be a part of anything that went in. This is how it knows, without a sign, that `longest` may give back either of its arguments.

A function can also keep what it is given. Then the calls are checked, even through other functions:

```zeus E0302
def remember(names: String[], name: String)
  names.push(name)
end

def note(names: String[], i: Int)
  remember(names, "user #{i}")
end

let names: String[] = []
note(names, 0)
arena
  note(names, 1)
end
print(names)
```

```error
error[E0302]: `note` keeps a value in an array that lives longer than this `arena`
  --> main.zs:12:3
   |
12 |   note(names, 1)
   |   ^^^^^^^^^^^^^^
   = help: `push_copy` at main.zs:2 copies the string to where the array lives
   = `zeus fix` can apply this: `push_copy`
```

The first call to `note` is right and the second is not, and it says which line to change, in another function than the one that it points at.

## What it costs

**It refuses programs that are right.** Two numbers know less than you do:

```zeus E0302
def kind(line: String) -> String
  return "error" if line.includes?("failed")

  "fine"
end

let kinds: String[] = []
for i in 0...3
  arena
    line = "job #{i} failed"
    kinds.push(kind(line))
  end
end
print(kinds)
```

`kind` only gives texts that are written in the program, and these last for ever. But the compiler looks at the call, sees a text go in and a text come out, and supposes that one is a part of the other. In Rust you would write `&'static str` and it would compile. Here you write `push_copy`, and pay for a copy that nobody needed. That is the price of writing no signs: Zeus cannot be told that it is wrong.

**It does not tell you where to put an `arena`.** A program without one is right, and can hold 506 MB. Most need none, since everything goes when they end. Put one around the body of a loop that allocates and runs many times.

**It does not suit everything.** An arena gives all back at once. A cache that lives for weeks, and forgets one entry here and another there, wants memory that goes back piece by piece. Rust does this well, and so does a garbage collector. Zeus is for work that has a beginning and an end: a request, a file, a frame, a line.

## How we know that it holds

A check like this one is only worth something if it has no hole. So we have a program that [writes others at random](/docs/internals#random-programs), full of arenas inside loops, functions and blocks. Those that the compiler accepts run under AddressSanitizer, which sees every use of memory that was given back. There has to be none.

[Memory](/docs/memory) has all the rules, and the ways out when a program is refused. To see the table on your machine, from a copy of the [repository](https://github.com/solisoft/zeus):

```bash
python3 bench/memory/run.py
```
