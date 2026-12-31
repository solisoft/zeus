# Property-based testing in pure Zeus

Say what should hold for every value, and `prop.zs` looks for one that breaks it. Is the sum of an array always less than 20?

```text
res = check_ints(100, 5, -50, 50, 2) { |xs| xs.sum < 20 }
assert(res.ok, res.report)
```

The arguments are the number of trials, the longest array, the smallest and the largest value, and the seed. A failure gives the seed, the value that was drawn, and a simpler one that fails too:

```text
failed on trial 2 (seed 2): original=[-1, -14, 39], shrunk=[20]
```

- The same seed always draws the same values.
- `shrunk` stays in the range that you asked for.
- A property that stops with an error has failed, and the report says the error.
- A property gets a copy of its array, so it can test a function that works in place.

`check_int`, `check_text` and `check_f32s` do the same for a number, a text of printable ASCII and a `Float32[]` of a fixed length. A range has at most 2,147,483,647 integers.

| File | Purpose |
|---|---|
| `prop.zs` | `Rng`, the four `check_…` functions and what makes a value simpler |
| `test_prop.zs` | tests of the above |
| `test_ai_props.zs` | properties of [`tensor.zs`](../train/tensor.zs) and [`collab.zs`](../train/collab/collab.zs), written with `pure def` |

```bash
zeus test examples/prop
```
