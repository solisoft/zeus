def f(n: Int, m: Int?) -> Int
  match n
    0 | 0 => 1  #! E0216
    1 | x => 2  #! E0216
    0 | 3 => 4
    _ => 2
  end
end

def g(n: Int) -> Int
  match n
    0 | 1 => 1
    1 | 2 => 2  #! E0216
    _ | 4 => 2  #! E0216
  end
end

def h(m: Int?) -> Int
  match m
    3 | nil => 1
    5 | nil => 2  #! E0215
    4 | "a" => 2  #! E0202
    _ => 3
  end
end
a = 3 ?? throw "x"  #! E0215
let b: Int? = 3
b ?? throw "y"  #! E0208
c = b ?? throw 4  #! E0202
flag = true
flag |= false  #! E0202
