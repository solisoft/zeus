# The model for a web page, which keeps the arrays and calls `write`. Its weights
# are `Int8`, and each row has a scale: a quarter of the size. `shrink.zs` makes
# them.
#
#   zeus build examples/writer/scribe.zs --wasm
import "predict.zs"

# Reads `count` characters of `text` from place `from` on. The first `known` are
# there: after them, it writes each one that it draws. `chances` has a row for each
# character read. Gives the seed for the next call.
export def write(weights: Int8[], scales: Float32[], answers: Float32[], carried: Float32[], text: Byte[], from: Int, known: Int, count: Int, heat: Float32, seed: Int, chances: Float32[]) -> Int
  generate(weights, scales, answers, carried, text, from, known, count, heat, seed, chances)
end

export def sample(weights: Int8[], scales: Float32[]) -> Float32[]
  predict(weights, scales)
end
