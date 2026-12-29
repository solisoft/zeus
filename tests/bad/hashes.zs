def inner() -> Hash<String, String>
  let out: Hash<String, String> = {}
  arena
    let h: Hash<String, Int[]> = {}
    let kept: Hash<String, Int[]> = {}
    arena
      xs = [1]
      kept["a"] = xs  #! E0302
    end
    out = {"a": "b"}  #! E0301
  end
  out
end

let h: Hash<String, Int> = {}
g = {}  #! E0212
let bad: Hash<Float, Int> = {}  #! E0202
let none: Hash = {}  #! E0201
h[1] = 2  #! E0202
h["a"] = "b"  #! E0202
print(h.has("a"))  #! E0204
print(h == h, h)  #! E0202 E0202
i = Hash.new  #! E0204

def first(h: Hash<String, Int>) -> Int
  h.each do |k, v|
    return v if k != ""  #! E0206
  end
  h.each do |k|  #! E0203
    print(k)
  end
  0
end
