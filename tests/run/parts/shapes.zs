import "./deep/units.zs"
import "./words.zs"

struct Square
  side: Float
end

const SIDES = UNIT * 4
const _K = 1.0

def _half(x: Float) -> Float
  x / 2
end

# Called with the types of other files.
def _last<T>(xs: T[]) -> T
  xs[xs.length - 1]
end

def ends<T>(xs: T[]) -> T[]
  [xs[0], _last(xs)]
end

def area(s: Square) -> Float
  _half(s.side) * s.side * 2 * _K
end
