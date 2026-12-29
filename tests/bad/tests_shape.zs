test("a #{1}") do  #! E0101
  1
end

test("a")  #! E0101

it()  #! E0101

test("b") do |x|  #! E0101
end

describe("g") do
  x = 1  #! E0105
  test("t") do
  end

  describe("h") do
    print(1)  #! E0105
  end
end
