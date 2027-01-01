# `exp`, `log` and `tanh` on `Float32` and `Float32x8`: see `MATHS`.
import "./bits.zs"
import "./llvm.zs"

const _HERE = "exp log tanh"

def maths_here?(name: String) -> Bool
  _HERE.split(" ").includes?(name)
end

def maths_suffix(lanes: Int) -> String
  return "f32" if lanes == 1

  "v#{lanes}f32"
end

# Does a program use one of them, for one float or for a vector?
def maths_used?(text: String, lanes: Int) -> Bool
  _HERE.split(" ").any? { |f| text.includes?("@math.#{f}.#{maths_suffix(lanes)}(") }
end

# These functions in LLVM IR, for one float or for a vector.
def maths_text(lanes: Int) -> String
  out = MATHS.lines.map do |line|
    text = line
    text = line.split(" ").map { |w| _word(w, lanes) }.join(" ") unless line.starts_with?(";")
    text
  end
  out.join("\n") + "\n"
end

def _wide_ty(name: String, lanes: Int) -> String
  return name if lanes == 1

  "<#{lanes} x #{name}>"
end

def _in_all(ty: String, value: String, lanes: Int) -> String
  return value if lanes == 1

  "<#{Array.new(lanes, "#{ty} #{value}").join(", ")}>"
end

def _float_word(text: String) -> String
  case text
  when "inf" then "0x7FF0000000000000"
  when "-inf" then "0xFFF0000000000000"
  when "nan" then "0x7FF8000000000000"
  else hex64(float_bits(text.to_f.to_f32.to_f))
  end
end

def _word(w: String, lanes: Int) -> String
  value = w.delete_suffix(",")
  after_ = w.byteslice(value.bytesize, 1)
  float = _wide_ty("float", lanes)
  int = _wide_ty("i32", lanes)
  text = case value
  when "T" then float
  when "I" then int
  when "B" then _wide_ty("i1", lanes)
  else value
  end
  if value.starts_with?("~")
    text = _in_all("float", _float_word(value.delete_prefix("~")), lanes)
  elsif value.starts_with?("^")
    text = _in_all("i32", value.delete_prefix("^"), lanes)
  elsif text == value
    suffix = maths_suffix(lanes)
    text = value.replace(".S(T", ".#{suffix}(#{float}").replace(".S(I", ".#{suffix}(#{int}")
  end
  text + after_
end
