struct Body
  speed: Float32x8
end

let a: Body = JSON.parse("{}")  #! E0202
b = JSON.stringify(Floatx4.new(1.0))  #! E0202
c = JSON.dumps([1])  #! E0204 `stringify`
d = JSON.load("1")  #! E0204 `parse`
JSON.parse()  #! E0203
e = JSON.stringify(1, 2)  #! E0203
f = JSON.parse(3)  #! E0202
g = JSON.parse("{}")
print(g.name, g[0], g + 1)  #! E0204 E0202 E0202
JSON.stringify(g)  #! E0208
let h: Fn(Int) -> Int = JSON.parse("1")  #! E0201
