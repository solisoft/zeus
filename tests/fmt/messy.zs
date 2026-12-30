

# Top of the file.
import   "../run/parts/shapes.zs"
struct P
   x:Int
   end : Float32   # a field can have this name

   if: Bool
end
const   K=3   
# About f.
#   Indented words stay as they are.
export def f( a:Int,b : Int[] )->Int   # why

    x=a+ -1*K- 2      # one
    yy = !(x>3)and x<4 # two
    if yy or(x == -K)
      # inside


      return -x

    elsif x>1

      x+=1 if (x&3)==0
        else
      # nothing
    end
    let h:Hash<String , Hash<Int,Int>[]> = { "a" :[],"b"=>[] }
    h.each   do| k,v |
    print ( k,v.length , "a  #{ x+1 }" )


    print(k)
    end
    for i in 0 ... 3
      ys=[ 1 ,2,
          3,    # in
          a ]   # a column
      z = max2( [
      1, 2,
      ] ,   max2( [
        3 ],[]
      ))
      ys[ i ]=ys [0]. to_f . floor.to_i|z.length
    end
  text = "a
   b"  # after
    words = text
      .bytes
      .length
  words
end
def max2(a: Int[],b: Int[])->Int[]
  a
end
keep   shelf:Int [ ]=[ 1,2 ]
keep n=  3
extern def sin(x:Float)->Float
extern def cos(x:Float)->Float
print( f( 1 , [ 2 ] ) )# end
# last