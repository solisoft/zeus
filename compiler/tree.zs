# The tree that the parser builds: names and shapes, no types yet. A node cannot
# hold another one, which would have no size. So each kind of node is in an array
# of the tree, and a node holds the numbers of those inside it.

# A word of the program, and where it is.
struct Name
  text: String
  start: Int
  stop: Int
end

enum TypeForm
  Name(name: String)
  Array(of: Int)
  # `T?`
  Opt(of: Int)
  # `Hash<K, V>`
  Hash(key: Int, value: Int)
  # `Stack<Int>`: its name, and the types it is given.
  Of(name: Name, types: Int[])
  # `Fn(A, B) -> C`
  Fn(params: Int[], ret: Int)
end

struct TypeNode
  form: TypeForm
  start: Int
  stop: Int
end

# What runs the turns of a loop.
enum By
  # The core that comes to it, one after the other.
  One
  # All the cores: `parallel for`.
  Cores
  # The graphics card: `gpu for`.
  Card
end

enum BinOp
  Add
  Sub
  Mul
  Div
  Rem
  BitAnd
  BitOr
  BitXor
  Shl
  Shr
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
end

struct Arg
  name: Name?
  value: Int
end

enum ExprForm
  Whole(value: Int)
  Real(value: Float)
  Truth(value: Bool)
  Nil
  Text(text: String)
  # A text with `#{…}`.
  Interp(items: Int[])
  Name(name: String)
  # `Stack<Int>`, before `.new`.
  Type(name: String, types: Int[])
  Bin(op: BinOp, left: Int, right: Int)
  And(left: Int, right: Int)
  Or(left: Int, right: Int)
  # `a ?? b`
  OrElse(left: Int, right: Int)
  Not(of: Int)
  Neg(of: Int)
  Call(name: Name, args: Int[])
  # `a.b`, `a.b(…)` and `Type.new(…)`.
  Method(recv: Int, name: Name, args: Arg[])
  Index(of: Int, at: Int)
  Array(items: Int[])
  # Its keys and its values, one after the other.
  Hash(pairs: Int[])
  # `{ |x| … }`, `do |x| … end` or `fn(x) …`, always an argument.
  Block(vars: Name[], body: Int[])
  # `x = if …`, `x = match …`: the last expression of the way it takes.
  Choice(way: Int)
end

struct Expr
  form: ExprForm
  start: Int
  stop: Int
end

# What a value has to look like for an arm of a `match`.
enum PatForm
  # `_`
  Any
  # A new variable, which takes the value.
  Bind(name: String)
  Nil
  # A number, a text, `true` or `false`.
  Value(value: Int)
  # `Shape.Circle(r)`. Without parentheses it takes any value of the variant.
  Variant(owner: Name, name: Name, fields: Int[]?)
end

struct Pat
  form: PatForm
  start: Int
  stop: Int
end

struct Arm
  # One of them is enough: `0 | 7 => …`.
  pats: Int[]
  guard: Int?
  body: Int[]
end

# What runs after an error, and the name of its message.
struct Catch
  name: Name?
  body: Int[]
end

enum StmtForm
  Let(name: Name, ty: Int?, value: Int)
  Assign(target: Int, op: BinOp?, value: Int)
  Value(value: Int)
  If(cond: Int, yes: Int[], no: Int[])
  Match(on: Int, arms: Arm[])
  # Statements with their own variables: what a `case` stands for.
  Group(body: Int[])
  While(cond: Int, body: Int[])
  ForRange(by: By, name: Name, from: Int, to: Int, inclusive: Bool, body: Int[])
  ForEach(name: Name, iter: Int, body: Int[])
  # `xs.each do |x|`, `h.each do |k, v|`, and with `indexed`
  # `xs.each_with_index do |x, i|`. `at` is the word `each` itself.
  Each(at: Name, iter: Int, indexed: Bool, vars: Name[], body: Int[])
  Arena(body: Int[])
  Try(body: Int[], catch: Catch?, finally: Int[]?)
  Return(value: Int?)
  # The value of a block: its last expression, once the checker has found it.
  Give(value: Int)
  Break
  Next
end

struct Stmt
  form: StmtForm
  start: Int
  stop: Int
end

enum FnKind
  Normal
  # Callable from C, and so from Soli.
  Export
  # Defined in C.
  Extern
  # What a library keeps from one call to the next: `keep NAME = …`. The body is
  # one line, that declares a variable of this name.
  Keep
end

struct Param
  name: String
  ty: Int
  start: Int
  stop: Int
end

struct FnDecl
  kind: FnKind
  # Declared with `pure`: the checker refuses external side effects.
  pure: Bool
  name: Name
  # The type it belongs to, for a method.
  owner: Name?
  # The names of the types that a call decides: `<T>`.
  generics: Name[]
  # How many of them, at the start, are those of its struct.
  outer: Int
  params: Param[]
  ret: Int?
  # The end of its first line, which goes from `def` to the type it returns.
  head: Int
  body: Int[]
  start: Int
  stop: Int
end

struct VariantDecl
  name: Name
  fields: Param[]
end

struct StructDecl
  name: Name
  generics: Name[]
  fields: Param[]
  # It is an enum, and these are its variants with their fields.
  variants: VariantDecl[]?
  start: Int
  stop: Int
end

struct ConstDecl
  name: Name
  value: Int
end

# What `test("…") do` holds, with its name. Nothing calls it.
struct TestDecl
  title: String
  run: FnDecl
end

# The nodes of every file of a program.
struct Tree
  exprs: Expr[]
  stmts: Stmt[]
  types: TypeNode[]
  pats: Pat[]
end

struct Program
  # The paths, as they are written.
  imports: Name[]
  fns: FnDecl[]
  structs: StructDecl[]
  consts: ConstDecl[]
  main: Int[]
  tests: TestDecl[]
end

def new_tree -> Tree
  Tree.new([], [], [], [])
end

def new_program -> Program
  Program.new([], [], [], [], [], [])
end

def op_text(op: BinOp) -> String
  match op
    BinOp.Add => "+",
    BinOp.Sub => "-",
    BinOp.Mul => "*",
    BinOp.Div => "/",
    BinOp.Rem => "%",
    BinOp.BitAnd => "&",
    BinOp.BitOr => "|",
    BinOp.BitXor => "^",
    BinOp.Shl => "<<",
    BinOp.Shr => ">>",
    BinOp.Eq => "==",
    BinOp.Ne => "!=",
    BinOp.Lt => "<",
    BinOp.Le => "<=",
    BinOp.Gt => ">",
    BinOp.Ge => ">=",
  end
end

# The operator that a word writes.
def op_of(text: String) -> BinOp?
  case text
  when "+" then BinOp.Add
  when "-" then BinOp.Sub
  when "*" then BinOp.Mul
  when "/" then BinOp.Div
  when "%" then BinOp.Rem
  when "&" then BinOp.BitAnd
  when "|" then BinOp.BitOr
  when "^" then BinOp.BitXor
  when "<<" then BinOp.Shl
  when ">>" then BinOp.Shr
  when "==" then BinOp.Eq
  when "!=" then BinOp.Ne
  when "<" then BinOp.Lt
  when "<=" then BinOp.Le
  when ">" then BinOp.Gt
  when ">=" then BinOp.Ge
  else nil
  end
end

# The name of the function that makes what `name` keeps. No program has it.
def maker(name: String) -> String
  "keep #{name}"
end
