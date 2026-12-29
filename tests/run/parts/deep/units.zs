# Two files may import each other.
import "../shapes.zs"

const UNIT = 1

def unit_square -> Square
  Square.new(side: 1.0)
end
