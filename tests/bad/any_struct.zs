struct Stack<T>
  items: T[]
end

struct Pair<A, B>
  first: A
  second: B
end

struct Map<K, V>
  h: Hash<K, V>
end

struct Outer<K>
  m: Map<K, Int>
end

struct Point
  x: Int
end

let a: Stack = Stack.new(items: [1])  #! E0201
let b: Stack<Int, Int> = Stack.new(items: [1])  #! E0203
let c: Point<Int> = Point.new(1)  #! E0203
d = Stack.new(items: [])  #! E0213
let e: Stack<Int> = Stack.new(items: ["a"])  #! E0202
let f: Map<Float, Int> = Map.new({})  #! E0213
let g: Outer<Float>[] = []  #! E0213
let h: Array<Int> = [1]  #! E0201 `Int[]`
let i: Int<Int> = 1  #! E0203
let j: Stak<Int> = 1  #! E0201 `Stack`
k = Stack.make(1)  #! E0204
let l: Stack<Int> = Stack<Float>.new([1])  #! E0202
m = Pair.new(1)  #! E0203
n = Pair.new(first: 1, frist: 2)  #! E0204 `first`
o = Stack  #! E0201
p = Stack.new([1]).item  #! E0204 `items`
q = Pair.new(1, 2).third  #! E0204
print(Stack.new([1]))  #! E0202
r = Stack.new([1]) == Stack.new([1])  #! E0202
