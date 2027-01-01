# The typed tree: what the checker proves and the code generator trusts. As in
# `tree.zs`, a node has the numbers of those inside it.
import "./tree.zs"
import "./types.zs"

# A piece of the source, from a byte to the one before another.
struct Span
  start: Int
  stop: Int
end

# Where the memory behind a value may live, as arena depths: 0 is the program
# itself (string literals), 1 is the caller's arena, 2 and up are the `arena`
# blocks around the code.
#
# `hi` is the shortest-lived memory the value may reach, so it bounds where the
# value may go. `lo` is the longest-lived array it may reach that can hold
# references: a reference may be stored through the value only if it lives at
# least that long. Parameters have `lo` 0, since only the caller knows.
struct Region
  lo: Int
  hi: Int
end

# The `lo` of a value that reaches no such array.
const FAR = 0x7fffffffffffffff

def nowhere -> Region
  Region.new(FAR, 0)
end

def join_regions(a: Region, b: Region) -> Region
  Region.new([a.lo, b.lo].min, [a.hi, b.hi].max)
end

enum Builtin
  Print
  Swap
  Clock
  Assert
  Panic
  # Ends the program.
  Exit
  ArrayLen
  Push
  PushCopy
  # Adds the bytes of a text to an array of them. This one and the four after it
  # are for the functions of the compiler that are written in Zeus.
  Append
  # The text that the bytes of an array are, without a copy: nothing changes the
  # array after that.
  AsText
  # How many of the 16 bytes of a text from an index stand for themselves between
  # the quotes of a JSON text.
  Plain
  # Where the program is, as a number, and an error at such a place.
  Here
  FailAt
  Pop
  StrLen
  StrByteSize
  StrByte
  StrByteSlice
  StrBytes
  BytesToStr
  Sqrt
  Abs
  Floor
  Ceil
  Round
  ToStr
  IntToFloat
  FloatToInt
  # From any float to the one the expression has.
  ToFloat
  Sum
  Dot
  # The lowest and the highest number of an array that is not empty.
  Min
  Max
  # A vector from one number for all its lanes, or from one for each.
  Lanes
  # One of them.
  Lane
  LanesSum
  LanesMin
  LanesMax
  LanesSame
  # The lowest and the highest of two vectors, lane by lane.
  LanesLeast
  LanesMost
  # A vector from the elements of an array that start at an index, and back.
  Load
  Store
  # The same memory as numbers of another type, in a new array.
  Recast
  # `xs.slice(from, to)`, for a builtin that only reads it now: the elements stay
  # where they are.
  View
  HashLen
  HashGet
  HashHas
  HashDelete
  HashKeys
  HashValues
  # A whole number to `Int`.
  Widen
  # From an `Int`. Only `Byte` takes those that do not fit: it keeps their low
  # bits.
  Narrow
  Sort
  # The items of an array in the order of the keys of another.
  SortBy
  # Cuts an array that was made longer than what went in it.
  SetLen
  # Do two arrays share memory? They are the same one, or a host gave two parts
  # of one.
  SameArray
  # A whole number to a whole power.
  Power
  # A function of C on floats, of 64 or of 32 bits: `sin`, `pow`.
  Math(name: String)
  # A function of the runtime.
  Native(name: String)
end

# A value for a field, by the number of the field.
struct Filled
  field: Int
  value: Int
end

enum TForm
  Int(value: Int)
  Float(value: Float)
  Bool(value: Bool)
  Str(text: String)
  Concat(items: Int[])
  Var(id: Int)
  Bin(op: BinOp, left: Int, right: Int)
  And(left: Int, right: Int)
  Or(left: Int, right: Int)
  Not(of: Int)
  Neg(of: Int)
  Call(fn_: Int, args: Int[])
  Builtin(op: Builtin, args: Int[])
  # An element of an array, or the value of a key.
  Index(of: Int, at: Int)
  Field(of: Int, field: Int)
  Array(items: Int[])
  ArrayFill(size: Int, value: Int)
  # An array whose items are not set yet.
  ArrayRoom(size: Int)
  # Each key, then its value.
  Hash(pairs: Int[])
  # Fields in the order they were written, which is the order they run in.
  Struct(fields: Filled[])
  With(base: Int, fields: Filled[])
  # Statements to run first, for the value after them.
  Do(first: Int[], value: Int)
  Block(block: Int)
  # What a method that gives no value leaves after its changes.
  Nothing
  # Calls the block that a parameter holds.
  CallBlock(block: Int, args: Int[])
  Error
end

struct TExpr
  form: TForm
  ty: Int
  reg: Region
  at: Span
end

# A loop whose turns run on several cores.
struct Parallel
  # `gpu for`: the graphics card runs them, when there is one.
  card: Bool
  # The number of the turn.
  var: Int
  # The loop has totals, and this is the number of the part of its turns that
  # each core takes, or -1.
  part: Int
  from: Int
  to: Int
  inclusive: Bool
  # The turns are those of `0...wide`, or some of them. -1 without one.
  wide: Int
  # Stop the program when two arrays that have to differ are the same one.
  guards: Int[]
  # Runs the turns from its first parameter to its second one.
  turns: Int
  at: Span
end

# A block given to a function. Its body uses the variables around it.
struct TBlock
  params: Int[]
  # The variables it creates, its parameters included: from the first to the one
  # before the last.
  own: Int
  own_end: Int
  body: Int[]
  ret: Int
end

enum TStmtForm
  # Writes a variable, or a field inside one.
  Set(var: Int, path: Int[], value: Int)
  # Writes an element of an array or the value of a key, or a field inside one.
  # `known`: the element exists, and there is nothing to check.
  Store(arr: Int, at: Int, path: Int[], value: Int, known: Bool)
  Value(value: Int)
  If(cond: Int, yes: Int[], no: Int[])
  # `breaks`: a `break` leaves it.
  While(cond: Int, body: Int[], breaks: Bool)
  ForRange(var: Int, from: Int, to: Int, inclusive: Bool, body: Int[])
  Parallel(loop: Int)
  # `index` counts from 0, and has the number of turns after the loop, or is -1.
  ForEach(var: Int, index: Int, arr: Int, body: Int[])
  ForHash(key: Int, value: Int, hash: Int, body: Int[])
  Arena(body: Int[])
  # A `try` with a `catch`, whose variable has the message, or is -1. `own` has
  # the variables that only the body uses.
  Catch(body: Int[], own: Int[], var: Int, after: Int[], at: Span)
  # A `try` with a `finally`, which runs in any case, before what the body wanted
  # to do: go on, leave, or fail.
  Finally(body: Int[], own: Int[], after: Int[], at: Span)
  Return(value: Int?)
  Break
  Next
end

struct Effects
  prints: Bool
  allocates: Bool
  calls_c: Bool
  # It reads files or the environment.
  reads_system: Bool
  # It changes files, reads the input or ends the program.
  changes_system: Bool
  # It takes elements out of an array.
  shortens: Bool
  # It uses what the library keeps.
  keeps: Bool
  # It runs a block that it is given, whose own effects count for the caller.
  runs_block: Bool
end

# Only the program can assign a variable: the others are set for it.
enum SetBy
  Program
  # It starts with a copy of what the caller gives, and the program can assign
  # it, but not its fields.
  Caller
  Loop
  Pattern
end

struct Var
  name: String
  ty: Int
  reg: Region
  set_by: SetBy
  # Its name where it is declared. Empty for one that the compiler makes.
  at: Span
end

# A parameter or a field: its name and its type.
struct Slot
  name: String
  ty: Int
end

struct TFn
  name: String
  # Its name in the IR: two files can have a private function of one name.
  symbol: String
  kind: FnKind
  # Declared with `pure`: external side effects are refused.
  pure: Bool
  # The variables that the library keeps from one call to the next, and the
  # function that makes each. They come after the parameters.
  keeps: Filled[]
  # It has types that a call decides. Only the versions made for the calls are
  # compiled, and `made_from` tells which function they come from, or is -1.
  generic: Bool
  made_from: Int
  # For a method, the fields that it may write. It returns them before its own
  # value, whose type is `own_ret`.
  method: Bool
  changes: String[]
  own_ret: Int
  # The value that a method runs on comes last.
  params: Slot[]
  ret: Int
  vars: Var[]
  body: Int[]
  calls: Int[]
  # It can be running more than once at the same time: it calls itself, or
  # something that calls it back.
  recursive: Bool
  effects: Effects
  at: Span
  # The end of its first line.
  head: Int
end

struct Variant
  name: String
  fields: Slot[]
  # The field of the struct where each one is.
  slots: Int[]
end

struct TStruct
  name: String
  # The names of the types that it leaves open, as `T` in `struct Stack<T>`. Each
  # use with other types is a struct of its own.
  generics: String[]
  # Which struct it was made from, or -1, and with which types.
  of: Int
  types: Int[]
  # One of these types is not known: only a function that is not compiled uses it.
  open: Bool
  fields: Slot[]
  # It is an enum: its first field is the number of the variant.
  variants: Variant[]
  at: Span
end

struct Module
  types: Types
  structs: TStruct[]
  # The declared functions, then the file's own statements as the last one.
  fns: TFn[]
  exprs: TExpr[]
  stmts: TStmtForm[]
  blocks: TBlock[]
  loops: Parallel[]
end

def new_module -> Module
  Module.new(new_types(), [], [], [], [], [], [])
end

def ty_name(m: Module, ty: Int) -> String
  match m.types.forms[ty]
    TyForm.Basic => basic_name(ty),
    TyForm.Array(of) => "#{ty_name(m, of)}[]",
    TyForm.Hash(k, v) => "Hash<#{ty_name(m, k)}, #{ty_name(m, v)}>",
    TyForm.Struct(id) => begin
      s = m.structs[id]
      if s.generics.empty?
        s.name
      else
        "#{s.name}<#{s.generics.join(", ")}>"
      end
    end
    TyForm.Opt(of) => "#{ty_name(m, of)}?",
    TyForm.Fn(params, ret) => begin
      gives = "Void"
      gives = ty_name(m, ret) if ret != VOID
      "Fn(#{params.map { |p| ty_name(m, p) }.join(", ")}) -> #{gives}"
    end
  end
end
