import "./parts/shapes.zs"
import "parts/../parts/words.zs"
import "./parts/words.zs"

const _K = 100

# Private to this file: the two others have a `_half` and a `_K` too.
def _half(n: Int) -> Int
  n / _K
end

s = Square.new(side: 4.0)
print(area(s), SIDES, _half(900), twice("ab"))

# UNIT is not imported here, so this is a new variable.
UNIT = "local"
print(UNIT)

struct Local
  n: Int
end

# The type of this file goes into a function of another one.
print(ends([Local.new(1), Local.new(2), Local.new(3)])[1].n, ends(["a", "b"])[1])
