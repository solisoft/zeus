# What the compiler has to say about a program: where, why, and how to correct it.

# An edit that answers a mistake. `safe` means that the program keeps its
# meaning, so that `zeus fix` may apply it without asking.
struct Fix
  start: Int
  stop: Int
  text: String
  safe: Bool
end

struct Diag
  code: String
  start: Int
  stop: Int
  message: String
  help: String?
  fix: Fix?
end

# An error goes up as a text, which cannot say where it is. So a mistake is put
# in a list first, and `STOP` only says that it is there.
const STOP = "(the mistake is the last one of the list)"

def mistake(code: String, start: Int, stop: Int, message: String) -> Diag
  Diag.new(code, start, stop, message, nil, nil)
end

def helped(d: Diag, help: String) -> Diag
  Diag.new(d.code, d.start, d.stop, d.message, help, d.fix)
end

def fixed(d: Diag, start: Int, stop: Int, text: String, safe: Bool) -> Diag
  Diag.new(d.code, d.start, d.stop, d.message, d.help, Fix.new(start, stop, text, safe))
end
