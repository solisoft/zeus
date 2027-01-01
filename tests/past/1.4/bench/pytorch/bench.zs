# Fair training and matmul benchmark for Zeus vs PyTorch (25,088-param 4-head Transformer).
#
#   zeus build bench/pytorch/bench.zs --native -o target/bench_zeus_train
#   ZEUS_THREADS=1 ./target/bench_zeus_train
import "../../examples/train/data.zs"
import "../../examples/train/optim.zs"
import "../../examples/train/tensor.zs"
import "../../examples/train/transformer.zs"

corpus = "zeus builds fast native code with arenas and types. "
loader = new_text_loader(corpus, SEQ, 4, 42)
model = new_transformer(1)
opt = adamw_for(model.weights, 0.02, 0.01)
steps = 250

t0 = clock()
last_loss = 0.0
for step in 0...steps
  opt.lr = cosine_lr(step, steps, 0.02, 0.002, 20)
  arena
    batch = loader.next_batch
    tape = new_tape()
    loss = model.loss(tape, batch)
    last_loss = tape.item(loss)
    tape.backward(loss)
    clip_grad_norm(tape, 2.0)
    opt.step(tape)
  end
end
train_ms = (clock() - t0) * 1000.0

t_gen0 = clock()
sample = model.write("zeus builds ", 24)
gen_ms = (clock() - t_gen0) * 1000.0

# 512x512 Float32 matmul forward + backward (median of 10 runs, synced by reading grads).
a = rand_weights(512, 512, 1)
b = rand_weights(512, 512, 2)
tg = rand_weights(512, 512, 3)
let mm_times: Float[] = []
sink = 0.0
for _ in 0...10
  s = clock()
  arena
    tape = new_tape()
    pa = tape.param(512, 512, a)
    pb = tape.param(512, 512, b)
    y = tape.matmul(pa, pb)
    loss = tape.mse_loss(y, tape.value(512, 512, tg))
    tape.backward(loss)
    sink += (tape.nodes[pa].grad[0] + tape.nodes[pb].grad[0]).to_f
  end
  mm_times.push((clock() - s) * 1000.0)
end
mm_times = mm_times.sort
med_mm = (mm_times[4] + mm_times[5]) / 2.0

print("train_ms=#{train_ms.round(2)}")
print("gen_ms=#{gen_ms.round(2)}")
print("final_loss=#{last_loss.round(4)}")
print("matmul512_ms=#{med_mm.round(2)}")
print("sync_sink=#{sink.round(8)}")
print("sample=#{sample}")
