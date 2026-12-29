struct A<T>  #! E0213
  x: A<T[]>[]
end

struct B<T>  #! E0209
  x: B<T>
end

struct C<T>
  v: T
end

struct D  #! E0209
  c: C<D>
end

struct E<T>  #! E0209
  f: F<T, Int>?
end

struct F<A1, B1>  #! E0213
  e: E<A1>
end

struct G<T>  #! E0209
  x: G<T[]>
  y: T
end

let a: A<Int>[] = []
b = B.new(1)
let e: E<Int>[] = []
let g: G<Int>[] = []
print(a.length, e.length)
