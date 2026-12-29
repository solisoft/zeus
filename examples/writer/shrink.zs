# Makes the weights four times smaller, for a web page:
#
#   zeus run examples/writer/shrink.zs WEIGHTS.bin SMALL.bin
#
# Each row of a table becomes whole numbers from -127 to 127 and one scale. The
# file has all the numbers, then all the scales.
import "model.zs"

assert(System.argv.length == 2)
model = open_model(System.argv[0])
all = sizes()
let small: Int8[] = []
let scales: Float32[] = []
for t in 0...all.length
  columns = all[t][1]
  for r in 0...all[t][0]
    row = model.tables[t].slice(r * columns, (r + 1) * columns)
    most = [row.max ?? 0, -(row.min ?? 0)].max
    scale = [most / 127, 0.0000001].max.to_f32
    row.each { |x| small.push((x / scale).round.to_i8) }
    scales.push(scale)
  end
end
File.write(System.argv[1], small.to_bytes)
File.append(System.argv[1], scales.to_bytes)
print(small.length, scales.length)
