def keep(rows: String[][])
  let best: String[]? = nil
  while rows.length > 0
    if best != nil
      best.push("a#{rows.length}")
    end
    best = rows[0]
  end
end
def late(names: String?[])
  names.push("a#{names.length}")
end
let all: String[][] = [[]]
let some: String?[] = []
keep(all)
late(some)
arena
  keep(all)  #! E0302 `push_copy`
  late(some)  #! E0302
end
let t: String? = nil
arena
  t = "a#{1}"  #! E0301
end
def made() -> String?
  arena
    "a#{1}"  #! E0301
  end
end
let mine: String[]? = nil
mine = []
def swap_in(rows: String[][]) -> Int
  let mine: String[]? = nil
  mine = []
  mine = rows[0]  #! E0302
  mine.length
end
export def f(x: Int?) -> Int  #! E0211
  x ?? 0
end
