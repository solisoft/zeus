# Demo: 4 honest contributors + 1 malicious attacker under Local SGD.
#
#   zeus run examples/train/collab/demo.zs
import "collab.zs"

naive_loss = run_simulation(false)
robust_loss = run_simulation(true)
print("4 honest + 1 poisoned contributor (80 rounds x 8 local SGD steps):")
print("  naive mean loss:              #{naive_loss.round(4)}")
print("  norm-clip + Q8 trimmed mean:  #{robust_loss.round(4)}")
