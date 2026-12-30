# The temple of the site, from sixty places around it: the time in the middle.
import "../examples/temple.zs"

let pixels: Byte[] = Array.new(840 * 520 * 4, 0)
let times: Float[] = []
for turn in 0...60
  start = clock()
  draw(pixels, 840, 0.6 + turn.to_f32 * 0.1047, 0.8, 0.45, 0.3)
  times.push(clock() - start) if pixels[1000] >= 0
end
print("temple: #{(times.sort[30] * 10_000.0).round.to_f / 10.0} ms")
