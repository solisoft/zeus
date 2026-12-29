struct Totals
  sums: Int[]
  n: Int

  def add(x: Int)
    @sums[0] += x
  end

  def count -> Int
    @n += 1
    @sums.push(@n)
    @n
  end
end

t = Totals.new([0], 0)
all = [t, t]
parallel for i in 0...2
  t.add(i)  #! E0214
  all[i].count  #! E0214
end
