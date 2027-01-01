# How to train a model

After 160,000 games against itself, a network of 6,401 numbers takes 80 points out of 100 at Connect Four from a player that wins when it can and stops your line when it cannot. Nobody told the network what a good board looks like. It found out in seven seconds, on the eight cores of a Ryzen 7 255.

Here it is, in your browser. Play it as it was before its training, then after:

<!-- figure duel -->

This post builds that model from nothing. It needs no data to download, no graphics card and no library other than the one in the [examples of Zeus](https://github.com/solisoft/zeus/tree/main/examples/train). Then it tells what happened when we did the same for real, with chess and card games: what worked, and the mistakes that cost us the most time.

## What training is

Forget networks for a moment. Here are four parcels, what they weigh and what they cost to send. We guess that the cost is `a * weight + b`, and let the program find `a` and `b`:

```zeus run
# What four parcels weigh, and what each cost to send.
weights = [1.0, 2.0, 3.0, 4.0]
costs = [5.1, 7.9, 11.0, 14.1]

# We guess that a cost is a * weight + b, and start without knowing a or b.
a = 0.0
b = 0.0
for step in 0..2000
  error = 0.0
  slope_a = 0.0
  slope_b = 0.0
  for i in 0...4
    gap = a * weights[i] + b - costs[i]
    error += gap * gap / 4.0
    # how fast the error grows when a grows a little, then when b does
    slope_a += 2.0 * gap * weights[i] / 4.0
    slope_b += 2.0 * gap / 4.0
  end
  print("step #{step}: cost = #{a.round(2)} * weight + #{b.round(2)}, error #{error.round(3)}") if [0, 1, 10, 100, 2000].includes?(step)
  a -= 0.05 * slope_a
  b -= 0.05 * slope_b
end
```

```output
step 0: cost = 0 * weight + 0, error 102.058
step 1: cost = 2.76 * weight + 0.95, error 2.905
step 10: cost = 3.27 * weight + 1.25, error 0.101
step 100: cost = 3.08 * weight + 1.81, error 0.013
step 2000: cost = 3.01 * weight + 2, error 0.007
```

Every training does these four things, whatever its size:

1. **Guess**, with the numbers it has.
2. **Measure the error** against the right answers.
3. **Find the slope**: for each number, does the error grow or shrink when this number grows a little?
4. **Move each number a little**, down the slope. Then start again.

The numbers that move are the weights of the model. Here there are two. The model that plays has 6,401, and the one that writes in [the documentation](/docs/model) has 1.9 million. With more than a few, nobody wants to write the slopes by hand, so a library finds them. Ours is called a tape: it records each operation of the guess, and goes through them backwards.

## The model

A model takes numbers and gives numbers, so we first choose how it sees a board. We give it one input for each place and each player, which is 1 where there is a stone and 0 elsewhere. What it gives back is one number, from -1, lost, to 1, won, for whoever plays now.

In between there is one layer of 64 neurons:

```zeus from examples/four/model.zs
  # From the inputs of several boards, [count, INPUTS], to what each is worth, [count, 1].
  def predict(tape: Tape, x: Int) -> Int
    w1 = tape.param(INPUTS, HIDDEN, @w1)
    b1 = tape.param(1, HIDDEN, @b1)
    w2 = tape.param(HIDDEN, 1, @w2)
    b2 = tape.param(1, 1, @b2)
    h = tape.relu(tape.add_bias(tape.matmul(x, w1), b1))
    tape.tanh_op(tape.add_bias(tape.matmul(h, w2), b2))
  end
```

This model does not choose a move. It only judges a board. To play, the program tries each column, asks the model what the other player would think of the result, and keeps the move that leaves them worst off. That is looking one move ahead, and a short search can look further, with the model as the judge of where it ends:

```zeus from examples/four/play.zs
  for column in moves(board)
    worth = 0.0 - look(model, board.drop(column), further - 1, -100.0, 0.0 - top)
    if worth > top
      top = worth
      best = column
    end
  end
```

The training below looks one move ahead, because it has to play many games. An application can take its time.

## Where the right answers come from

With the parcels we had the right answers. Nobody has a list of Connect Four boards with what each is worth, so the model makes its own: it plays against itself, and the end of the game is the answer for every board on the way. A board seen by the player who went on to win is worth 1. For the other player, it is worth -1.

This is a crude teacher. One bad move at the end, and twenty good boards are called lost. But the accidents differ from one game to the next, and what stays when you average thousands of them is what the boards have in common.

Two details decide whether it works:

- **The games must differ.** A model that always plays its best move plays the same game forever. Here the first two moves are random, and so is one in six after that.
- **The games must be new.** Each round plays 4,000 games with the model of the moment, learns from them once, and throws them away.

Games do not depend on each other, so a `parallel for` gives them to [all the cores](/docs/cores).

## The loop

These are the four steps again, on 512 boards at a time:

```zeus from examples/four/learn.zs
    for step in 0...lessons.boards.length / BATCH
      arena
        batch = some_of(lessons, dice)
        tape = new_tape()
        said = model.predict(tape, tape.value(BATCH, INPUTS, batch.x))
        tape.backward(tape.mse_loss(said, tape.value(BATCH, 1, batch.y)))
        opt.step(tape)
      end
    end
```

`predict` guesses, `mse_loss` measures the error, `backward` finds the 6,401 slopes and `opt.step` moves the weights. The [`arena`](/docs/memory) frees the tape and everything on it at the end of each step. Here is the whole run:

```text
0 games, 0 s: error 1.102, 67.7 % against any move, 10.7 % against the careful player
20000 games, 0.7 s: error 0.977, 95.1 % against any move, 37.1 % against the careful player
40000 games, 1.4 s: error 1.007, 96.3 % against any move, 50.5 % against the careful player
60000 games, 2.3 s: error 0.965, 98.3 % against any move, 62.2 % against the careful player
80000 games, 3.2 s: error 0.956, 98.3 % against any move, 72.6 % against the careful player
100000 games, 4.1 s: error 0.934, 99.2 % against any move, 79.2 % against the careful player
120000 games, 5.1 s: error 0.947, 99.2 % against any move, 77.3 % against the careful player
140000 games, 6.2 s: error 0.916, 99.3 % against any move, 79.5 % against the careful player
160000 games, 7.3 s: error 0.905, 99.1 % against any move, 80 % against the careful player
Looking 4 moves ahead instead of 1: 98 % against the careful player
```

<!-- figure learning -->

It starts at 67.7 % against a player that moves at random, before it has learned anything: the program takes a line of four when it sees one, and that alone beats chance. Against the careful player, the same program takes 10.7 %.

Each figure comes from 4,000 games, so it can be off by a point or two: the 79.2 and the 77.3 in the middle say the same thing. The random numbers come from a seed, and the whole run gives the same weights each time, bit for bit, with sixteen threads or with one. With one it takes 14 seconds.

## Look at the right number

The error in that output goes from 1.1 to 0.9, which looks like nothing. Two things explain it. At the start of a game nobody can know who will win, and random moves turn games around, so most of the error can never go away. And the games change at each round, since the model that plays them does.

An error alone says nothing, then. Put it next to **the error of something stupid**. A model that answers 0 to every board, without looking, has an error of 0.983 on games like the last ones. That is the number to beat.

And measure it **on games that the model has not learned from**. Here is why. We took 1,000 games, and let a new model see them again and again:

<!-- figure by-heart -->

On the games it sees, it gets better all the time. On other games it gets better up to the fourth time, then worse. After 64 times it does worse than the model that always says 0: it has learned those 1,000 games by heart, accidents included. If you print only the lower line, you find out on the day the model plays.

So have your training print three things: the error on examples kept aside, the error of something stupid on the same ones, and a score at the real task, against an opponent that never changes.

## Use it

The weights go in a file of 25,604 bytes. A few lines make a [library](/docs/integrations) of the model:

```zeus from examples/four/four.zs
# Read at the first call, and kept for the next ones.
keep player = _trained("four.bin")
```

```bash
zeus build examples/four/four.zs --lib -o native/libfour.so
```

Your application gives the columns played so far, and gets the next one. In [Soli](/docs/soli), with `four.bin` in the folder of the application:

```soli
four = Zeus.load("four")
print(four.answer([3, 3, 2, 2]))   # 1
```

Here both players have put a stone in column 3, then in column 2. A third stone on the bottom row, in 1 or 4, makes three in a row with room on both sides, and nobody can stop that. The library finds it because it looks four moves ahead. With one move, the same weights play 2 and miss the win.

That is the last line of the run above: 80 % with one move, 98 % with four. A model this small knows what good boards have in common, and a search sees what is about to happen. They go well together, and the answer still comes in 17 µs.

[Python](/docs/python), [Ruby](/docs/ruby) and [C](/docs/c) load the same library.

The board at the top of this page has the same model again, [for the browser](/docs/browser):

```bash
zeus build examples/four/duel.zs --wasm
```

That makes 12 KB of WebAssembly. A page has no files, so JavaScript fetches the weights and hands them over. The rules, the search and the model are the same Zeus, and give the same moves.

## The same thing, for real

[DefyCards](https://defycards.solisoft.net) is a site where you play cards and chess, against people or against programs. We have just trained its programs this way, in Zeus. Chess went the furthest:

- The network has 98,689 weights, and judges the boards where a search ends, as above.
- It learned for 30 minutes on 16 threads of a Ryzen 9 9950X: 933,433 games against itself, and 71 million positions.
- Against the strongest level we had before, with the same tenth of a second to think, it takes 84 % of the points, give or take 3, over 410 games. That is about 290 Elo.

It plays better and it costs more: a move takes about 45 ms instead of 25.

Poker, tarot, belote and coinche got their own networks, which learned mostly by playing against themselves. They all beat the programs they replaced, by margins that go from very large at poker to small at tarot with five players, where we measured 2.7 points a deal, give or take 2.2. At tarot the network alone was weaker than the search it was meant to replace, and the two together are stronger than either.

## What we got wrong

**We asked the network for everything.** Our first chess network judged a position from nothing. After 25 minutes it was as good as the old program, which counts the pieces, and no better: it had spent its time learning that a queen is worth more than a pawn. The one that won starts from that count and only learns what to add to it. If you already know something, give it to the model.

**We learned by heart.** With little data we went over the same chess positions 12 times. On new games the error was 0.158, against 0.156 for counting the pieces. Four times gave 0.1525. At tarot, 50,000 situations seen 5 times made a player worse than before, and a million seen twice made a better one. New examples are worth more than another look at the old ones.

**We had a bug that looked like a bad model.** The chess program added the correction of the network several times over in the middle of a series of captures. It took 6 % of the points. Nothing crashed, and the error of the network was fine. Before you train longer, check that the program that plays and the one that learns agree on the same board. For Connect Four, [a test does it](https://github.com/solisoft/zeus/blob/main/examples/four/test_four.zs).

**We let the model cheat.** At tarot, some cards lie face down until the end of the deal. Our first inputs included them. The model was excellent in training, and could not have been in a real game. A test found it: change what a player cannot see, and the inputs must stay the same.

## When this is the wrong tool

- **When you can compute the answer.** Connect Four was solved in 1988, and a program that looks to the end never loses when it begins. Ours can lose. It is here because it is small enough to read.
- **When you need a large model.** All of the above runs on a processor because the networks are small, and because 80 to 87 % of the time goes into playing the games, which a graphics card would not do for us. For a large Transformer it is the other way round. Zeus has [`gpu for`](/docs/graphics-card), and its training library is small and young next to PyTorch.
- **When you cannot score it.** If you cannot say in one number what better means, decide that first.

## Try it

The example is 399 lines long, without its tests. With [Zeus installed](/docs/getting-started):

```bash
git clone https://github.com/solisoft/zeus
cd zeus
zeus run examples/four/learn.zs --native four.bin      # the training above
zeus run examples/four/by_heart.zs --native four.bin   # the same games again and again
```

Then change something, and see whether the last column moves. We tried two things. Six times more games, about a minute, take the model from 80 % to 92.5 %. With 256 neurons instead of 64 as well, it takes two minutes and reaches 96.6 %.

To go further, [Train your own](/docs/train) describes the library: optimizers, tokenizers, and Transformers that learn to write.
