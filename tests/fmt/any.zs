struct   Stack < T >
  items:T [ ]
  def map < U > ( f : Fn ( T )->U )->Stack < U >
    Stack < U > . new( [ ] )
  end
end
let s:Stack < Int> = Stack<Int>.new([ ] )
let m : Pair<Stack<Int> , Hash<String,Int > > [ ] = [ ]
MIN=3
a = 1
print(a<MIN , MIN>a, MIN<a)
