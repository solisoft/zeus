# The native side keeps the compact weights in Zeus.
import "predict.zs"

keep model_bytes = File.read("public/js/zeus/scribe.bin").bytes
keep weights = Int8.from_bytes(model_bytes.slice(0, 1867776))
keep scales = Float32.from_bytes(model_bytes.slice(1867776, model_bytes.length))

export def sample() -> Float32[]
  predict(weights, scales)
end
