# The ways round: a method, a function, a hash, an exchange, a part of a value.
struct Book
  words: String[]
  lines: String[][]
  best: String?

  def add(word: String)
    @words.push(word)
  end

  def crown(word: String)
    @best = word
  end

  def forget
    @words = []
  end
end

keep book = Book.new(words: [], lines: [], best: nil)
keep counts: Hash<String, Int[]> = {}
keep table: Int[][] = [[1], [2]]
keep other: Int[] = [0]

def put(all: String[], word: String)
  all.push(word)
end

def both(all: Int[][], row: Int[])
  put_row(all, row)
end

def put_row(all: Int[][], row: Int[])
  all[0] = row
end

export def by_method(word: String)
  book.add(word)  #! E0302
  book.crown(word)  #! E0301
  book.forget  #! E0301
end

export def by_function(word: String)
  put(book.words, word)  #! E0302
  both(table, [1, 2])  #! E0302
end

export def by_hash(word: String)
  counts[word] = [1]  #! E0302
end

export def by_name(word: String)
  words = book.words
  words.push("#{word}!")  #! E0302
  row = table[0]
  row.push(3)
  table[1] = table[0]
  table.push([4])  #! E0302
end

export def by_block(text: String)
  words = text.split(",")
  words.each { |w| book.words.push(w) }  #! E0302
  other = words.map { |w| w.length }  #! E0301
end

export def by_part(text: String)
  words = text.split(",")
  book.lines.push(words)  #! E0302
  for word in words
    book.words.push_copy(word)
    book.words[0] = word  #! E0302
  end
end
