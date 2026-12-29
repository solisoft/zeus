struct Rng
  n: Int
  def next->Int
      @n+=1
      -@n
  end
  # Again.
  def twice(f: Fn(Int)->Void)
    f( @next )
    f(self . next)
  end



  # Both.
  def pair->Int
    @next+@next
  end

  step: Int
end
r=Rng.new(1,1)
r . twice { |x| print(x) }
