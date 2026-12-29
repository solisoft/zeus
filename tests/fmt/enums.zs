enum  Shape
  Circle( radius:Float ) , Rect(w : Float,h:Float)
  Empty
  def area->Float
    match  self
        Shape . Circle(r)=>r*r ,
      # The rest.
      Shape.Rect(w,h)  if w==h=>w
      Shape.Rect(w,_)=>begin
      x=w
          x
      end ,

      _=>- 1.0
    end
  end
end
enum Light
  Red
end
x=if 1>2
1
 else
  2
end
case x
  when 1,2..3 then print( "a" )
  when  4
      print("b")
   else print("c")
end
y=f( match x
1=>"a"
_=>"b"
end , 3)
return if x>3
z = [ case
when x>1 then 2
else 3
end ]
begin=3
print(begin)
