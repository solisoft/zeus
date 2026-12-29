struct P
name:String ?
xs : Int ? [ ]
end
def f<T>( x:T ? ,y :Hash<String,Int ?> )->T ?
return nil if x==nil
x??nil
end
let ys:Int[] ? =nil
n=f( 3,{} )??- 1
n??=4
print( n .nil? )
