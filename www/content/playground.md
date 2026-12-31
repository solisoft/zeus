# Zeus playground

Change the inputs, then run each function in your browser. These three functions run as [WebAssembly](/docs/browser). The source is fixed and your data stays on this page. To edit the functions themselves, [download the source](https://github.com/solisoft/zeus/blob/main/examples/playground.zs) and follow the [tutorial](/docs/tutorial).

## Mean of a sample

Try the eight measurements below, then remove all of them to trigger the assertion.

```zeus from examples/playground.zs
export def mean(samples: Float[]) -> Float
  assert(samples.length > 0, "Enter at least one sample")
  samples.sum / samples.length
end
```

## Highest scores

Change the limit or add a score. [Sorting](/docs/api#array-sort) creates a new array, so the input order stays intact.

```zeus from examples/playground.zs
export def top(values: Int[], limit: Int) -> Int[]
  assert(limit >= 0, "The limit must be positive or zero")
  values.sort.reverse.take(limit)
end
```

## Initials

Enter a name or phrase. Two consecutive spaces produce an empty word, which the loop skips.

```zeus from examples/playground.zs
export def initials(text: String) -> String
  letters = ""
  for word in text.split(" ")
    next if word.empty?

    letters += word.substring(0, 1)
  end
  letters.upcase
end
```

## Run locally

From the repository root, copy `examples/playground.zs` to `try.zs`. Add `print(mean([2.0, 4.0, 6.0]))` at the end and run `zeus run try.zs`. Change the body of the function and run the same command again.
