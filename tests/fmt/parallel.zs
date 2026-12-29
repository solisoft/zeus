xs=Array.new( 3,0 )
parallel   for i in 0 ... 3
xs[ i ]=i
    if i==2
xs[i]+=1
end
end
parallel=xs.sum
print( parallel )
