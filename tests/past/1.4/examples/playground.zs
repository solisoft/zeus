# The examples on /docs/playground. Each one works in the browser or a library.
export def mean(samples: Float[]) -> Float
  assert(samples.length > 0, "Enter at least one sample")
  samples.sum / samples.length
end

export def top(values: Int[], limit: Int) -> Int[]
  assert(limit >= 0, "The limit must be positive or zero")
  values.sort.reverse.take(limit)
end

export def initials(text: String) -> String
  letters = ""
  for word in text.split(" ")
    next if word.empty?

    letters += word.substring(0, 1)
  end
  letters.upcase
end
