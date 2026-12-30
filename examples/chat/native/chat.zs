# A conversation with a model of the Qwen3 family, for the Soli application
# around: the model and the conversation stay from one call to the next.
import "../../qwen/gguf.zs"
import "../../qwen/model.zs"
import "../../qwen/talk.zs"
import "../../qwen/words.zs"

# How many pieces a conversation has at most, and an answer.
const ROOM = 2048
const MOST = 700
# How often it says something else than the likeliest: never with 0.
const HEAT = 0.3
# Who has not asked for more of its answer since then has left.
const PATIENCE = 20.0

struct Talk
  # Who has the model: a number for each question, or 0 when it is free.
  ticket: Int
  tickets: Int
  asked_at: Float
  # The conversation in pieces, where each question starts, and what the model
  # has read of it.
  ids: Int[]
  starts: Int[]
  read: Int[]
  written: Int
  # The bytes of a letter that is not whole yet.
  rest: Byte[]

  def start -> Int
    return 0 if @ticket > 0 and clock() - @asked_at < PATIENCE

    @tickets += 1
    @ticket = @tickets
    @asked_at = clock()
    @written = 0
    @ids.clear
    @starts.clear
    @rest.clear
    @ticket
  end

  def check(ticket: Int)
    throw "another question has taken the model" if ticket != @ticket

    @asked_at = clock()
  end

  # Forgets the first questions until there is room for an answer.
  def make_room
    first = 0
    while first < @starts.length - 1 and @ids.length - @starts[first] > ROOM - MOST
      first += 1
    end
    return if first == 0

    from = @starts[first]
    for i in from...@ids.length
      @ids[i - from] = @ids[i]
    end
    for _ in 0...from
      @ids.pop
    end
  end

  # How many pieces at the start the model has read already.
  def known -> Int
    count = 0
    # It has to read one at least, to go on from there.
    while count < @read.length and count < @ids.length - 1 and @read[count] == @ids[count]
      count += 1
    end
    while @read.length > count
      @read.pop
    end
    count
  end
end

keep file = open_gguf(getenv("CHAT_MODEL") ?? "model/Qwen3-0.6B-Q8_0.gguf")
keep words = words_of(file)
keep model = model_of(file, ROOM)
keep talk = Talk.new(
  ticket: 0,
  tickets: 0,
  asked_at: 0.0,
  ids: [],
  starts: [],
  read: [],
  written: 0,
  rest: []
)

# A new question. It gives a number for the calls that follow, or 0 while the
# model answers another one.
export def start -> Int
  talk.start
end

# What was said before, from the first question to the last one.
export def question(ticket: Int, text: String)
  talk.check(ticket)
  talk.starts.push(talk.ids.length)
  ask(talk.ids, words, text)
end

export def answered(ticket: Int, text: String)
  talk.check(ticket)
  answer(talk.ids, words, text)
end

# Some more of the answer. Nothing comes after its end.
export def more(ticket: Int) -> String
  talk.check(ticket)
  talk.make_room if talk.written == 0
  while talk.written < MOST and talk.ids.length < ROOM
    model.seen = talk.known
    last = model.read(talk.ids.slice(model.seen))
    for i in talk.read.length...talk.ids.length
      talk.read.push(talk.ids[i])
    end
    piece = drawn(model.scores(last), HEAT)
    break if ends?(words, piece)

    talk.ids.push(piece)
    talk.written += 1
    text = whole_letters(talk.rest, words.pieces[piece])
    return text if text.length > 0
  end
  talk.ticket = 0
  ""
end

# The one who asked has left.
export def leave(ticket: Int)
  talk.ticket = 0 if ticket == talk.ticket
end

# The letters that these bytes finish. Those of the last one can stay for later.
def whole_letters(rest: Byte[], piece: String) -> String
  for b in piece.bytes
    rest.push(b)
  end
  count = rest.length
  at = count - 1
  while at > 0 and at > count - 4 and rest[at] & 0xc0 == 0x80
    at -= 1
  end
  if at >= 0 and rest[at] >= 0xc0
    size = 2
    size = 3 if rest[at] >= 0xe0
    size = 4 if rest[at] >= 0xf0
    count = at if at + size > count
  end
  text = rest.slice(0, count).to_s
  left = rest.slice(count)
  rest.clear
  for b in left
    rest.push(b)
  end
  text
end
