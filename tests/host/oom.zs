# Allocates in every way there is, in three arenas: see oom.c.
export def squares(n: Int) -> Int[]
  let out: Int[] = []
  for i in 0...n
    out.push(i * i)
  end
  out
end

export def work(rounds: Int, seen: Int[]) -> String
  let names: String[] = []
  total = 0
  for i in 0...rounds
    arena
      big = Array.new(20000, i)
      let grown: Int[] = []
      for x in big
        grown.push(x + 1)
      end
      arena
        text = "round #{i}: #{grown.length}"
        names.push_copy(text)
        total += text.bytes.length
      end
      total += grown[-1]
      seen[0] = i + 1
    end
  end
  all = ""
  for name in names
    all = all + name + ";"
  end
  "#{total} #{all}"
end
