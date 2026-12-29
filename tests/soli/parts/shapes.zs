import "./deep/units.zs"
import "./words.zs"

const SIDES = UNIT * 4

def _half(x: Float) -> Float
  x / 2.0
end

def area(side: Float) -> Float
  _half(side) * side * twice("a").length
end
