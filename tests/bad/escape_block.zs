# A block cannot take a value out of the arena where it was made.
def give(f: Fn(Int[]) -> Void)
  f([5])
end

def id(f: Fn() -> Int[][]) -> Int[][]
  f()
end

def both(f: Fn() -> Int[][], g: Fn(Int[][]) -> Void)
  g(f())
end

def inside(f: Fn(Int[]) -> Void)
  arena
    f([2])  #! E0301
  end
end

def down(n: Int, f: Fn(Int[]) -> Void)
  f([n])
  arena
    down(n - 1, f) if n > 0  #! E0301
  end
end

def push(all: Int[][], f: Fn() -> Int[])
  all.push(f())  #! E0302
end

def old(f: Fn() -> Int[][])
  arena
    r = id(f)
    r.push([1])  #! E0302
  end
end

let all: Int[][] = [[0]]
let one: Int[] = []
arena
  give() { |x| all.push(x) }  #! E0302
  give() { |x| one = x }  #! E0301
  r = id() { all }
  r.push([1])  #! E0302
  both(fn() all, fn(x) { x.push([1]) })  #! E0302
  one = [[1]].filter { |x| x[0] > 0 }[0]  #! E0301
  s = [1].map { |x| all }
  s[0].push([1])  #! E0302
end
one = [1, 2].reduce(fn(a, x) {
  let b = a
  arena
    b = [x]  #! E0301
  end
  b
}, [0])
rows = [1].map do |x|
  arena
    [x]  #! E0301
  end
end
