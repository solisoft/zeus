import "../run/parts/shapes.zs"

def area(n: Int) -> Int  #! E0207
  n
end

UNIT = 3
print(UNIT, _half(2.0), twice("a"))  #! E0201 E0201
print(_K)  #! E0201
let none: Squar = 1  #! E0201 `Square`
SIDES = 5  #! E0207
