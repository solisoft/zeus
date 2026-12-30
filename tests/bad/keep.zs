struct Book
  words: String[]
  n: Int

  def renew
    @words = ["x"]
  end
end

keep book = Book.new(words: [], n: 0)
keep names: String[] = []
keep last = "none"
keep state: Book? = nil
keep around = after + 1  #! E0210
keep after = around + 1
keep twice = 2
keep twice = 3  #! E0207
const LIMIT = 1
keep LIMIT = 4  #! E0207
keep empty = []  #! E0212
keep nothing = nil  #! E0212

# Only what its host calls can use it.
def helper -> Int
  book.n  #! E0201
end

# What a call makes ends with it.
export def fill(word: String) -> Int
  names.push(word)  #! E0302
  names.push("fine")
  names.push_copy(word)
  last = word  #! E0301
  last = "fine"
  state = Book.new(words: [], n: 1)  #! E0301
  book.n += 1
  book.n
end

export def counted -> Int
  twice += 1
  twice
end

# A parameter cannot have its name.
export def hides(twice: Int) -> Int  #! E0207
  twice + 1
end

export def both -> Int
  counted() + 1  #! E0207
end

def inside -> Int
  counted()  #! E0207
end

parallel for i in 0...4
  counted()  #! E0207
end
