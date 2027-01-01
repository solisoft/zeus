# Types are numbers: two that are the same have the same one. `Types` has what
# each is made of.

const INT = 0
const FLOAT = 1
# A `Float` of 32 bits: half the memory, twice as many in one instruction.
const FLOAT32 = 2
const BOOL = 3
# Storage for one byte. It widens to `Int`, and all arithmetic is on `Int`.
const BYTE = 4
# The same with a sign, on 8, 16 and 32 bits.
const INT8 = 5
const INT16 = 6
const INT32 = 7
# Storage for half a `Float32`, which it widens to.
const FLOAT16 = 8
# Vectors: 8 floats of 32 bits, and 4 of 64 bits.
const FLOAT32X8 = 9
const FLOATX4 = 10
const STR = 11
const VOID = 12
# Already reported: agrees with everything, so that one mistake is one error.
const WRONG = 13
# There is no type: nothing says which one is wanted.
const NONE = -1

enum TyForm
  Basic
  Array(of: Int)
  # Keys are `Int` or `String`.
  Hash(key: Int, value: Int)
  Struct(id: Int)
  # A value, or nil.
  Opt(of: Int)
  # A block, which only a parameter can hold: what it takes, what it gives.
  Fn(params: Int[], ret: Int)
end

struct Types
  forms: TyForm[]
  # What each is made of, as text, to its number.
  known: Hash<String, Int>
end

def new_types -> Types
  Types.new(Array.new(WRONG + 1, TyForm.Basic), {})
end

def _ty_of(t: Types, key: String, form: TyForm) -> Int
  old = t.known.get(key)
  return old if old != nil

  t.forms.push(form)
  t.known[key] = t.forms.length - 1
  t.forms.length - 1
end

def array_ty(t: Types, of: Int) -> Int
  _ty_of(t, "#{of}[]", TyForm.Array(of))
end

def hash_ty(t: Types, key: Int, value: Int) -> Int
  _ty_of(t, "#{key}:#{value}", TyForm.Hash(key, value))
end

def struct_ty(t: Types, id: Int) -> Int
  _ty_of(t, "s#{id}", TyForm.Struct(id))
end

# `t?`. One that already accepts nil stays as it is.
def opt_ty(t: Types, of: Int) -> Int
  return of if opt?(t, of)

  _ty_of(t, "#{of}?", TyForm.Opt(of))
end

def fn_ty(t: Types, params: Int[], ret: Int) -> Int
  _ty_of(t, "#{params.map { |p| p.to_s }.join(",")}>#{ret}", TyForm.Fn(params, ret))
end

def opt?(t: Types, ty: Int) -> Bool
  inner_ty(t, ty) >= 0
end

# What is in an optional type, or NONE.
def inner_ty(t: Types, ty: Int) -> Int
  return NONE if ty < 0

  match t.forms[ty]
    TyForm.Opt(of) => of,
    _ => NONE,
  end
end

# The type of the items of an array, or NONE.
def item_ty(t: Types, ty: Int) -> Int
  return NONE if ty < 0

  match t.forms[ty]
    TyForm.Array(of) => of,
    _ => NONE,
  end
end

def array_ty?(t: Types, ty: Int) -> Bool
  item_ty(t, ty) >= 0
end

def hash_ty?(t: Types, ty: Int) -> Bool
  return false if ty < 0

  match t.forms[ty]
    TyForm.Hash(_, _) => true,
    _ => false,
  end
end

def key_ty(t: Types, ty: Int) -> Int
  match t.forms[ty]
    TyForm.Hash(key, _) => key,
    _ => NONE,
  end
end

def value_ty(t: Types, ty: Int) -> Int
  match t.forms[ty]
    TyForm.Hash(_, value) => value,
    _ => NONE,
  end
end

# The struct that a type is, or -1.
def struct_of(t: Types, ty: Int) -> Int
  return -1 if ty < 0

  match t.forms[ty]
    TyForm.Struct(id) => id,
    _ => -1,
  end
end

def fn_ty?(t: Types, ty: Int) -> Bool
  return false if ty < 0

  match t.forms[ty]
    TyForm.Fn(_, _) => true,
    _ => false,
  end
end

# The type to compute with, for one that only stores, or NONE.
def wide_ty(ty: Int) -> Int
  return INT if ty == BYTE or ty >= INT8 and ty <= INT32
  return FLOAT32 if ty == FLOAT16

  NONE
end

def lanes_ty?(ty: Int) -> Bool
  ty == FLOAT32X8 or ty == FLOATX4
end

# What a vector is made of, and how many times.
def lane_ty(ty: Int) -> Int
  return FLOAT32 if ty == FLOAT32X8

  FLOAT
end

def lane_count(ty: Int) -> Int
  return 8 if ty == FLOAT32X8

  4
end

# The vector of these floats, or NONE.
def vector_ty(ty: Int) -> Int
  return FLOAT32X8 if ty == FLOAT32
  return FLOATX4 if ty == FLOAT

  NONE
end

def whole_ty?(ty: Int) -> Bool
  ty == INT or ty >= BYTE and ty <= INT32
end

def float_ty?(ty: Int) -> Bool
  ty == FLOAT or ty == FLOAT32 or ty == FLOAT16
end

def number_ty?(ty: Int) -> Bool
  whole_ty?(ty) or float_ty?(ty)
end

# Does this type have less numbers than `Int`?
def ends_ty?(ty: Int) -> Bool
  ty >= BYTE and ty <= INT32
end

# The lowest and the highest number that fits.
def low_of(ty: Int) -> Int
  case ty
  when INT8 then - 128
  when INT16 then - 32768
  when INT32 then - 2147483648
  else 0
  end
end

def high_of(ty: Int) -> Int
  case ty
  when INT8 then 127
  when INT16 then 32767
  when INT32 then 2147483647
  else 255
  end
end

# The name of a type that is not made of others.
def basic_name(ty: Int) -> String
  names = ["Int", "Float", "Float32", "Bool", "Byte", "Int8", "Int16", "Int32", "Float16", "Float32x8", "Floatx4"]
  return names[ty] if ty < names.length
  return "String" if ty == STR
  return "nothing" if ty == VOID

  UNKNOWN
end

# Stands for a type that nobody knows yet, and is in no name.
const UNKNOWN = "\u{0}"
