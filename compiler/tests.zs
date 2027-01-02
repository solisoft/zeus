# `zeus test`: runs the tests of some files, each in its own process, so one that
# stops does not stop the others.
import "./tree.zs"
import "./sources.zs"
import "./check.zs"
import "./build.zs"
import "./host.zs"
import "./hash.zs"

# Tells a program of tests which one to run.
const _WHICH = "ZEUS_TEST_NUMBER"
# A test that takes longer has probably lost its way.
const _LONGEST = 60

# Makes a program that runs one of its tests.
def _only_tests(tree: Tree, prog: Program) -> Program
  t = tree
  t.exprs.push(Expr.new(ExprForm.Text(_WHICH), 0, 0))
  t.exprs.push(Expr.new(ExprForm.Call(Name.new("getenv", 0, 0), [t.exprs.length - 1]), 0, 0))
  t.stmts.push(Stmt.new(StmtForm.Let(Name.new(_WHICH, 0, 0), nil, t.exprs.length - 1), 0, 0))
  prog.main.clear
  prog.main.push(t.stmts.length - 1)
  prog.tests.each_with_index do |one, i|
    t.exprs.push(Expr.new(ExprForm.Name(_WHICH), 0, 0))
    t.exprs.push(Expr.new(ExprForm.Text(i.to_s), 0, 0))
    last = t.exprs.length - 1
    t.exprs.push(Expr.new(ExprForm.Bin(BinOp.Eq, last - 1, last), 0, 0))
    t.exprs.push(Expr.new(ExprForm.Call(Name.new(one.run.name.text, 0, 0), []), one.run.start, one.run.stop))
    t.stmts.push(Stmt.new(StmtForm.Value(last + 2), 0, 0))
    t.stmts.push(Stmt.new(StmtForm.If(last + 1, [t.stmts.length - 1], []), 0, 0))
    prog.main.push(t.stmts.length - 1)
  end
  keep_tests(prog)
end

# The program with its tests as functions.
def keep_tests(prog: Program) -> Program
  prog.with(fns: prog.fns + prog.tests.map { |t| t.run }, tests: [])
end

# ---- running them -----------------------------------------------------------

struct TestsAsked
  # Files, and folders to look into.
  paths: String[]
  # Only the tests whose name has this text.
  filter: String?
  # How many at the same time, or 0 for one on each core.
  jobs: Int
  json: Bool
end

struct Test
  which: Int
  name: String
  line: Int
end

# A file with tests.
struct Suite
  path: String
  tests: Test[]
  plan: Plan?
  # The kept files that it uses.
  used: String[]
  # It does not compile: for people, and for tools.
  broken: String?
  why: String
end

struct Spot
  file: String
  line: Int
  column: Int
end

# How a test went.
struct Outcome
  error: String?
  at: Spot?
  output: String
  # In thousandths of a millisecond.
  time: Int
end

const _FIND = "cd \"$2\" && find . -type d \\( -name '.?*' -o -name target -o -name node_modules \\) -prune \\
  -o -name '*.zs' -print"

# Every `.zs` file in a folder, in order, except in those that hide or that tools fill, and
# in links to other folders, which can go round.
def zeus_files(temp: String, folder: String) -> String[]
  run_lines(temp, _FIND, [folder])
  found = File.lines(temp + "/said").filter { |f| f.starts_with?("./") }
  # As folders are read: by the names, one level after the other.
  found = found.sort_by { |f| f.replace("/", "\u{1}") }
  before = folder.delete_suffix("/") + "/"
  before = "" if folder == "."
  found.map { |f| before + f.delete_prefix("./") }
end

# Those that have tests.
def _tested_in(h: Host, folder: String) -> String[]
  let all: String[] = []
  for path in zeus_files(h.folder, folder)
    # Most files have no tests, and need no reading in full.
    arena
      if File.is_file(path)
        text = File.read(path)
        all.push_copy(path) if text.includes?("test(") or text.includes?("it(")
      end
    end
  end
  all
end

# Writes what clang needs for the tests of a file, in the folder of `h`.
def _suite_of(h: Host, path: String, filter: String?, opts: Wanted, colors: Bool) -> Suite
  let l: Loaded? = nil
  try
    l = load(path, opts.own, {})
  catch e
    throw "cannot read #{path}: #{e}"
  end
  return Suite.new(path, [], nil, [], nil, "") if l == nil

  let tests: Test[] = []
  diags = l.diags
  if diags.empty?
    l.prog.tests.each_with_index do |t, i|
      if filter == nil or t.title.includes?(filter)
        tests.push(Test.new(i, t.title, place(l.src, t.run.start).line))
      end
    end
    return Suite.new(path, [], nil, [], nil, "") if tests.empty?

    done = check(l.src, l.tree, _only_tests(l.tree, l.prog), true)
    if done.diags.empty?
      todo = plan(h, done.m, l.src, path, h.folder + "/program", opts)
      return Suite.new(path, tests, todo, h.used, nil, "")
    end
    diags = done.diags
  end
  Suite.new(path, [], nil, [], render_all(l.src, diags, colors), to_json(l.src, diags))
end

# Runs the test `$2` of the program `$1`. What it writes, how it ended and how long
# it took go beside `$3`.
const _ONE = "case $(date +%N) in
  *[!0-9]*|'') now() { perl -MTime::HiRes=time -e 'printf \"%d\", time * 1e9'; } ;;
  *) now() { date +%s%N; } ;;
esac
if command -v timeout > /dev/null; then
  limit() { timeout -s KILL \"$LONGEST\" \"$@\"; }
else
  limit() { perl -e 'alarm shift; exec @ARGV' \"$LONGEST\" \"$@\"; }
fi
export ZEUS_TEST_NUMBER=$2
start=$(now)
limit \"$1\" < /dev/null > \"$3.out\" 2> \"$3.err\"
code=$?
echo \"$code $(($(now) - start))\" > \"$3.end\""

const _EACH = "jobs=$2
[ \"$jobs\" != 0 ] || jobs=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)
LONGEST=$3 xargs -P \"$jobs\" -L 1 sh \"$1/one\" < \"$1/tests\""

# What the runtime says when a program stops: a message, then its place on a line of
# its own.
def _outcome(said: String, output: String, time: Int) -> Outcome
  text = said.delete_prefix("error: ")
  parts = text.split("\n  --> ")
  if parts.length > 1
    where = parts[-1].split(":")
    n = where.length
    if n > 2 and _number?(where[n - 1]) and _number?(where[n - 2])
      file = where.take(n - 2).join(":")
      spot = Spot.new(file, where[n - 2].to_i, where[n - 1].to_i)
      return Outcome.new(parts.take(parts.length - 1).join("\n  --> "), spot, output, time)
    end
  end
  Outcome.new(text, nil, output, time)
end

def _number?(text: String) -> Bool
  text != "" and text.bytes.all? { |b| b >= 48 and b <= 57 }
end

# How a test went, by what it left beside `at`.
def _ended(at: String) -> Outcome
  output = ""
  said = ""
  output = File.read(at + ".out") if File.is_file(at + ".out")
  said = File.read(at + ".err").rstrip if File.is_file(at + ".err")
  end_ = ["-1", "0"]
  end_ = File.read(at + ".end").rstrip.split(" ") if File.is_file(at + ".end")
  code = end_[0].to_i
  time = end_[1].to_i / 1000
  return Outcome.new(nil, nil, output, time) if code == 0
  return Outcome.new("cannot run the test", nil, output, time) if code < 0

  # Nothing tells a program that stops with `exit(137)` from one that is killed.
  if code > 128 and time >= _LONGEST * 1000000
    return Outcome.new("the test did not end in #{_LONGEST} seconds", nil, output, time)
  end
  return _outcome(said, output, time) unless said.empty?
  return Outcome.new("the test was stopped by the system (signal: #{code - 128})", nil, output, time) if code > 128

  Outcome.new("the test left with `exit(#{code})`", nil, output, time)
end

# Compiles the files and runs their tests. Did all of them pass?
def run_tests(w: TestsAsked, opts: Wanted) -> Bool
  start = clock()
  h = host_for(opts.own)
  try
    return _run_in(h, w, opts, start)
  finally
    end_host(h)
  end
end

def _run_in(h: Host, w: TestsAsked, opts: Wanted, start: Float) -> Bool
  let paths: String[] = []
  for p in w.paths
    if File.is_dir(p)
      _tested_in(h, p).each { |f| paths.push(f) }
    else
      paths.push(p)
    end
  end
  colors = not w.json and in_colors?(1)
  # What a file needs to be checked goes away with it. What is left of it is a text.
  let texts: String[] = []
  paths.each_with_index do |path, i|
    arena
      # With a folder of its own in that of the build, and its own list of files.
      inside = "#{h.folder}/#{i}"
      mkdir_p(inside)
      one = Host.new(inside, h.system, h.machine, h.clang, h.cache, copy_hash(h.base), [])
      texts.push_copy(JSON.stringify(_suite_of(one, path, w.filter, opts, colors)))
    end
  end
  let suites: Suite[] = texts.map { |t| _suite(t) }
  let plans: Plan[] = []
  for s in suites
    p = s.plan
    plans.push(p) if p != nil
    s.used.each { |f| h.used.push(f) }
  end
  programs = compile_all(h, plans)
  let lines: String[] = []
  n = 0
  suites.each_with_index do |s, i|
    next if s.plan == nil

    for t in s.tests
      words = [programs[n], t.which.to_s, "#{h.folder}/#{i}/#{t.which}"]
      lines.push(words.map { |x| xargs_word(x) }.join(" ") + "\n")
    end
    n += 1
  end
  File.write(h.folder + "/one", _ONE)
  File.write(h.folder + "/tests", lines.join(""))
  run_lines(h.folder, _EACH, [w.jobs.to_s, _LONGEST.to_s]) unless lines.empty?
  let ended: Outcome[][] = []
  suites.each_with_index { |s, i| ended.push(_all_ended(s, "#{h.folder}/#{i}/")) }

  count = 0
  failed = 0
  broken = 0
  suites.each_with_index do |s, i|
    broken += 1 if s.broken != nil
    count += ended[i].length
    failed += ended[i].filter { |o| o.error != nil }.length
  end
  passed = failed == 0 and broken == 0 and count > 0
  if w.json
    let files: String[] = []
    suites.each_with_index { |s, i| files.push(_suite_json(s, ended[i])) }
    print("{\"ok\":#{passed},\"files\":[#{files.join(",")}]}")
    return passed
  end

  suites.each_with_index { |s, i| _show(s, ended[i]) }
  last = "#{count} test#{_s(count)}"
  last = "no test found" if count == 0 and broken == 0
  last += ", #{failed} failed" if failed > 0
  last += ", #{broken} file#{_s(broken)} did not compile" if broken > 0
  print("#{last}, in #{((clock() - start) * 1000.0).to_i} ms")
  passed
end

def _suite(text: String) -> Suite
  let s: Suite = JSON.parse(text)
  s
end

def _all_ended(s: Suite, folder: String) -> Outcome[]
  let none: Outcome[] = []
  return none if s.plan == nil

  s.tests.map { |t| _ended(folder + t.which.to_s) }
end

def _s(n: Int) -> String
  return "" if n == 1

  "s"
end

def _show(s: Suite, ended: Outcome[])
  broken = s.broken
  if broken != nil
    print("FAIL #{s.path}\n\n#{broken}")
    return
  end
  return if s.tests.empty?

  n = s.tests.length
  failed = ended.filter { |o| o.error != nil }.length
  if failed == 0
    print("ok   #{s.path} (#{n} test#{_s(n)})")
  else
    print("FAIL #{s.path} (#{n} test#{_s(n)}, #{failed} failed)")
  end
  some = false
  ended.each_with_index do |o, i|
    error = o.error
    next if error == nil and o.output.empty?

    some = true
    print("\n  #{s.tests[i].name}")
    o.output.lines.each { |l| print("    | #{l}") }
    next if error == nil

    error.lines.each { |l| print("    #{l}") }
    at = o.at
    next if at == nil

    print("    --> #{at.file}:#{at.line}:#{at.column}")
    if File.is_file(at.file)
      lines = File.lines(at.file)
      print("    #{at.line} | #{lines[at.line - 1].trim}") if at.line <= lines.length
    end
  end
  print("") if some
end

def _suite_json(s: Suite, ended: Outcome[]) -> String
  file = JSON.stringify(s.path)
  return "{\"file\":#{file},\"check\":#{s.why},\"tests\":[]}" if s.broken != nil

  let tests: String[] = []
  ended.each_with_index do |o, i|
    t = s.tests[i]
    error = o.error
    ms = "#{o.time / 1000}.#{(o.time % 1000).to_s.lpad(3, "0")}"
    one = "{\"name\":#{JSON.stringify(t.name)},\"line\":#{t.line},\"ok\":#{error == nil}"
    one += ",\"ms\":#{ms},\"output\":#{JSON.stringify(o.output)}"
    if error != nil
      one += ",\"error\":{\"message\":#{JSON.stringify(error)}"
      at = o.at
      if at != nil
        one += ",\"file\":#{JSON.stringify(at.file)},\"line\":#{at.line},\"column\":#{at.column}"
      end
      one += "}"
    end
    tests.push(one + "}")
  end
  "{\"file\":#{file},\"tests\":[#{tests.join(",")}]}"
end
