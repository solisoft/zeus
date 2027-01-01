# Mathematics: `Math.sin(x)`, `x.pow(y)`, `n.even?`.
import "./diag.zs"
import "./tree.zs"
import "./types.zs"
import "./ir.zs"
import "./state.zs"
import "./exprs.zs"
import "./library.zs"

# The functions of `Math` that take one number, and two.
const ONE = "sin cos tan asin acos atan sinh cosh tanh exp log log2 log10 cbrt"
const TWO = "atan2 hypot"

# The methods of a number that are here.
const INT_METHODS = "pow gcd lcm even? odd? zero? positive? negative? between?"
const FLOAT_METHODS = "pow zero? positive? negative? between? nan? finite? infinite?"

# `Math.pi`, `Math.atan2(y, x)`.
def maths(c: Checker, name: String, name_at: Span, args: Arg[], at: Span) -> Int
  no_names(c, args)
  one = ONE.split(" ").includes?(name)
  two = TWO.split(" ").includes?(name)
  number = name == "pi" or name == "e"
  return _no_maths(c, name, name_at, args, at) unless one or two or number or name == "random"

  values = args.map { |a| wide(c, value_of(c, a.value, NONE)) }
  wanted = 0
  wanted = 1 if one
  wanted = 2 if two
  return bad(c, at) unless count?(c, "`Math.#{name}`", wanted, values.length, at)
  return plain(c, TForm.Float(Math.pi), FLOAT, at) if name == "pi"
  return plain(c, TForm.Float(Math.e), FLOAT, at) if name == "e"
  return native(c, "random", [], at) if name == "random"

  _floats(c, name, values, at)
end

# Calls a function on floats, all of the same type.
def _floats(c: Checker, f: String, args: Int[], at: Span) -> Int
  first = ty_of(c, args[0])
  here = ["exp", "log", "tanh"]
  if args.length == 1 and first == FLOAT32X8 and here.includes?(f)
    return plain(c, TForm.Builtin(Builtin.Math(f), args), FLOAT32X8, at)
  end
  for a in args
    ty = ty_of(c, a)
    next if number_ty?(ty)

    if lanes_ty?(ty)
      help = "#{here.map { |h| "`Math.#{h}`" }.join(", ")} take a `Float32x8`"
      err_help(c, "E0202", at_of(c, a), "`#{f}` does not take #{called(c, ty)}", help)
    elsif ty != WRONG
      what = "`Math.#{f}`"
      what = "`pow`" if f == "pow"
      err(c, "E0202", at_of(c, a), "#{what} takes numbers, and got #{called(c, ty)}")
    end
    return bad(c, at)
  end
  short = args.any? { |a| ty_of(c, a) == FLOAT32 }
  long = args.any? { |a| ty_of(c, a) == FLOAT and not literal_float?(c, a) }
  ty = FLOAT
  ty = FLOAT32 if short and not long
  if f == "cbrt"
    v = native(c, "cbrt", coerce_all(c, args, FLOAT), at)
    return v if ty == FLOAT
    return plain(c, TForm.Builtin(Builtin.ToFloat, [v]), ty, at)
  end
  plain(c, TForm.Builtin(Builtin.Math(f), coerce_all(c, args, ty)), ty, at)
end

# `x.exp`, which is `Math.exp(x)`, or "".
def in_maths(c: Checker, ty: Int, x: Span, name: String, alone: Bool) -> String
  return "" unless number_ty?(ty) and alone and ONE.split(" ").includes?(name)

  "Math.#{name}(#{text_at(c, x)})"
end

def _no_maths(c: Checker, name: String, name_at: Span, args: Arg[], at: Span) -> Int
  itself = "sqrt abs floor ceil round pow min max".split(" ").includes?(name) and not args.empty?
  texts = args.map { |a| text_at(c, expr_at(c, a.value)) }
  check_args(c, args)
  d = mistake("E0204", name_at.start, name_at.stop, "`Math` has no `#{name}`")
  if itself
    new = "[#{texts.join(", ")}].#{name}"
    if name != "min" and name != "max"
      x = "(#{texts[0]})"
      x = texts[0] if _simple?(c.tree.exprs[args[0].value].form)
      rest = ""
      rest = "(#{texts.slice(1).join(", ")})" if texts.length > 1
      new = "#{x}.#{name}#{rest}"
    end
    d = fixed(helped(d, "a number does it by itself"), at.start, at.stop, new, true)
  else
    all = ONE.split(" ") + TWO.split(" ") + ["pi", "e", "random"]
    d = helped(d, "it has #{all.join(", ")}")
    near = meant(name, all)
    d = fixed(d, name_at.start, name_at.stop, near, false) unless near.empty?
  end
  c.diags.push(d)
  bad(c, at)
end

def _simple?(form: ExprForm) -> Bool
  match form
    ExprForm.Name(_) => true,
    ExprForm.Real(_) => true,
    ExprForm.Whole(_) => true,
    ExprForm.Call(_, _) => true,
    ExprForm.Method(_, _, _) => true,
    _ => false,
  end
end

# The methods of numbers that are listed above. -1 when it is another one.
def of_maths(c: Checker, r: Int, name: String, args: Int[], at: Span) -> Int
  whole = ty_of(c, r) == INT
  all = FLOAT_METHODS
  all = INT_METHODS if whole
  return -1 unless all.split(" ").includes?(name)

  wanted = case name
  when "pow", "gcd", "lcm" then 1
  when "between?" then 2
  else 0
  end
  if args.length != wanted
    check_all(c, args)
    count?(c, "`#{name}`", wanted, args.length, at)
    return bad(c, at)
  end
  case name
  when "pow"
    by = wide(c, value_of(c, args[0], NONE))
    return _floats(c, "pow", [r, by], at) unless whole and whole_ty?(ty_of(c, by))
    return plain(c, TForm.Builtin(Builtin.Power, [r, coerce(c, by, INT)]), INT, at)
  when "gcd", "lcm" then return native(c, name, [r, typed(c, args[0], INT)], at)
  when "even?", "odd?"
    last = bin(c, BinOp.BitAnd, r, int_value(c, 1, at), at)
    odd = 0
    odd = 1 if name == "odd?"
    return bin(c, BinOp.Eq, last, int_value(c, odd, at), at)
  when "zero?" then return bin(c, BinOp.Eq, r, int_value(c, 0, at), at)
  when "positive?" then return bin(c, BinOp.Gt, r, int_value(c, 0, at), at)
  when "negative?" then return bin(c, BinOp.Lt, r, int_value(c, 0, at), at)
  end
  let out: Int[] = []
  r = hold(c, r, out)
  if name == "between?"
    low = hold(c, value_of(c, args[0], NONE), out)
    high = hold(c, value_of(c, args[1], NONE), out)
    above = bin(c, BinOp.Ge, r, low, at)
    below = bin(c, BinOp.Le, r, high, at)
    return bad(c, at) if ty_of(c, above) == WRONG or ty_of(c, below) == WRONG
    return after(c, out, plain(c, TForm.And(above, below), BOOL, at))
  end
  # `nan` is the only number that is not itself, and those that end give zero
  # when they are taken from themselves.
  itself = bin(c, BinOp.Eq, r, r, at)
  return after(c, out, negation(c, itself, at)) if name == "nan?"

  ends = bin(c, BinOp.Eq, bin(c, BinOp.Sub, r, r, at), int_value(c, 0, at), at)
  return after(c, out, ends) if name == "finite?"

  after(c, out, plain(c, TForm.And(itself, negation(c, ends, at)), BOOL, at))
end
