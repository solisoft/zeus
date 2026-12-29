def half( n:Int )->Int
      throw   "odd"  if n%2==1
  n/2
end
x=try
half( 3 )
   catch   e
  print( e )
 0
    finally
print("end")
   end
y = half(3)rescue   half( 5 )  rescue 0
for i in 0...3
try
next if i==1
print([try
half(i)
catch
-1
end, 2 ].length)
finally
  print( i )
end
end
print( x,y )
