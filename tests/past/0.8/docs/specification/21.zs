struct Counter
  n: Int

  def add(x: Int)
    @n += x
    throw "too much" if @n > 5
  end
end

c = Counter.new(1)
c.add(2)
try
  c.add(10)
catch e
  print(e, c.n)
end
