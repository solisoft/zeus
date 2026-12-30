# Writes `more` in `all`, from `start` on.
def put_at(all: Int[], more: Int[], start: Int)
  parallel for i in 0...more.length
    all[start + i] = more[i] * 10
  end
end

let all: Int[] = Array.new(6, 0)
put_at(all, [1, 2, 3], 2)
print(all)
