# Blocks.
def  go( n:Int,f:Fn( Int,Int )->Bool )->Int
return 1 if f( n,1 )
2
end
xs=[3,1]
ys=xs.map{|x|x*2}
ys=xs.map{ | x |
x*2
}
ys=xs.map {|x| if x>1
x
else
2
end }
print( xs.map do|x|
x+1
end.length )
print(xs.map { |x|
y=x+1
y*y
}.length,xs.any?{|x|x>1})
z=xs.reduce(fn( a,x )a+x,0)
z=xs.reduce(fn(a,x){a+x},0)
z=xs.reduce(fn(a,x){
b=a+x
b
},0)
w=go(1){|a,b|a==b}
w=go( 1 ){ true } if xs.all?{|x|x>0}
xs.each_with_index do|x,i|
print(x,i)
end
print("#{xs.map{|x|x+1}.length}")
h={"a":1}
def even?( n:Int )->Bool
n%2==0
end
xs.each{|x|print(x)}
xs.each { |x|
print(x) }
total=xs
.map do|x|
if x>1

x
else
arena
0
end
end

end
.reduce(fn(a,x)a+x,0)
rows=xs.map{|x|xs.map{|y|

y=x

if y>2
y
else
-y
end

}}
t=xs.map{|x|-x}.map{|x|[x]}.sort_by(fn(r)-r[0])
u=xs.map(fn(x)[x])
v=(xs.map{|x|x}).length|1
def  pair< T,U >( x:T,f:Fn( T )->U )->Hash<Int,Hash<Int,U>>
{ 1:{1:f( x )} }
end
