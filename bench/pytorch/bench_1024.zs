# 1024x1024 Float32 matmul forward + backward benchmark (median of 7 runs, synced by reading grads).
import "../../examples/train/tensor.zs"

n = 1024
a = rand_weights(n, n, 1)
b = rand_weights(n, n, 2)
tg = rand_weights(n, n, 3)
let times: Float[] = []
sink = 0.0
for _ in 0...7
  s = clock()
  arena
    t = new_tape()
    pa = t.param(n, n, a)
    pb = t.param(n, n, b)
    y = t.matmul(pa, pb)
    loss = t.mse_loss(y, t.value(n, n, tg))
    t.backward(loss)
    sink += (t.nodes[pa].grad[0] + t.nodes[pb].grad[0]).to_f
  end
  times.push((clock() - s) * 1000.0)
end
times = times.sort
print("zeus_1024_ms=#{times[3].round(2)}")
print("sync_sink=#{sink.round(8)}")
