# `zeus lsp`: the language server protocol, on the standard input and output.
# `editor.zs` has the answers.
import "./diag.zs"
import "./lexer.zs"
import "./debug.zs"
import "./sources.zs"
import "./ir.zs"
import "./names.zs"
import "./host.zs"
import "./tests.zs"
import "./editor.zs"

# What the server keeps from one message to the next. The files that were open keep
# their places here, as an editor opens them again.
struct Server
  # The folder of `prelude.zs`.
  own: String
  uris: String[]
  paths: String[]
  # There is one more than there are files, for the next one.
  texts: Byte[][]
  open: Bool[]
  folders: String[]
  # The files whose errors the editor shows.
  said: String[]
  now: ServerNow[]
end

struct ServerNow
  # Something changed since the errors were computed.
  stale: Bool
  # The editor can watch files for the server.
  watches: Bool
  stopped: Bool
end

# The texts as they are between two changes, and what was found in them.
struct Moment
  own: String
  # By the paths of the open files.
  edited: Hash<String, String>
  # The path of each one, by its address.
  paths: Hash<String, String>
  # The place of each one in `looks`, once it is looked at.
  places: Hash<String, Int>
  looks: Look[]
  # An error of the compiler must not end the server: these files have no look.
  broken: Hash<String, Bool>
end

struct Reply
  result: Json
  # It says why there is no answer, if it is not 0.
  code: Int
  why: String
end

# After so many questions without a change, what they left is freed.
const _QUESTIONS = 1000
const _UNKNOWN = -32601
const _FAILED = -32603
const _REFUSED = -32803

def serve(own: String) -> Int
  s = Server.new(own, [], [], [], [], [], [], [ServerNow.new(false, false, false)])
  while true
    s.texts.push([]) if s.texts.length == s.uris.length
    code = -1
    arena
      code = _until_a_change(s)
    end
    return code if code >= 0
  end
  0
end

# Answers until a text changes, or gives the exit code when it is the end.
def _until_a_change(s: Server) -> Int
  t = Moment.new("" + s.own, {}, {}, {}, [], {})
  for i in 0...s.uris.length
    next unless s.open[i]

    t.edited[s.paths[i]] = s.texts[i].to_s
    t.paths[s.uris[i]] = s.paths[i]
  end
  if s.now[0].stale
    s.now[0].stale = false
    for i in 0...s.uris.length
      _look_at(t, s.uris[i]) if s.open[i]
    end
    _say_errors(s, t)
  end
  for _ in 0..._QUESTIONS
    m = _next_message()
    # The editor is gone, without a word if it crashed.
    return 0 if m == nil

    method = _text(m, "method")
    next if method == ""
    if method == "exit"
      return 0 if s.now[0].stopped
      return 1
    end
    id = _get(m, "id")
    if _null?(id)
      return -1 if _hear(s, method, _get(m, "params"))

      next
    end
    # What an answer needs for itself goes away with it, but not the looks.
    uri = _text(m, "params.textDocument.uri")
    _look_at(t, uri) if method.starts_with?("textDocument/")
    arena
      r = Reply.new(Json.Null, _FAILED, "`#{method}` failed. This is a bug in Zeus.")
      try
        r = _answer(s, t, method, _get(m, "params"), uri)
      catch e
        System.warn("zeus: #{method}: #{e}")
      end
      if r.code == 0
        _write(Json.Hash({"jsonrpc": Json.String("2.0"), "id": id, "result": r.result}))
      else
        error = Json.Hash({"code": Json.Int(r.code), "message": Json.String(r.why)})
        _write(Json.Hash({"jsonrpc": Json.String("2.0"), "id": id, "error": error}))
      end
    end
  end
  -1
end

# ---- messages ---------------------------------------------------------------

# The next message, or `nil` at the end.
def _next_message -> Json?
  while true
    length = 0
    while true
      line = input()
      return nil if line == nil

      parts = line.trim.split(":")
      break if parts[0] == ""

      length = parts[1].trim.to_i if parts.length == 2 and parts[0].downcase == "content-length"
    end
    body = File.read_part("/dev/stdin", 0, length)
    return nil if body.bytesize < length

    # What cannot be read has no number to answer to.
    next unless utf8?(body)

    try
      let m: Json = JSON.parse(body)
      return m
    catch e
      next
    end
  end
  nil
end

def _write(m: Json)
  body = JSON.stringify(m)
  # `print` ends with a new line, which JSON allows after a value.
  print("Content-Length: #{body.bytesize + 1}\r\n\r\n#{body}")
end

def _tell(method: String, params: Json)
  _write(Json.Hash({"jsonrpc": Json.String("2.0"), "method": Json.String(method), "params": params}))
end

# What `a.b` is in a message, or `null`.
def _get(m: Json, path: String) -> Json
  one = m
  for key in path.split(".")
    match one
      Json.Hash(pairs) => one = pairs.get(key, Json.Null),
      _ => return Json.Null,
    end
  end
  one
end

def _null?(m: Json) -> Bool
  match m
    Json.Null => true,
    _ => false,
  end
end

def _true?(m: Json) -> Bool
  match m
    Json.Bool(b) => b,
    _ => false,
  end
end

def _text(m: Json, path: String) -> String
  match _get(m, path)
    Json.String(s) => s,
    _ => "",
  end
end

def _list(m: Json, path: String) -> Json[]
  match _get(m, path)
    Json.Array(items) => items,
    _ => [],
  end
end

def _place(m: Json, path: String) -> Position
  Position.new(_number(m, path + ".line"), _number(m, path + ".character"))
end

def _number(m: Json, path: String) -> Int
  match _get(m, path)
    Json.Int(n) => [n, 0].max,
    _ => 0,
  end
end

# ---- what the editor says ---------------------------------------------------

# Is a text another one now?
def _hear(s: Server, method: String, p: Json) -> Bool
  uri = _text(p, "textDocument.uri")
  i = s.uris.index_of(uri)
  case method
  when "initialized"
    _watch() if s.now[0].watches
    return false
  when "textDocument/didOpen"
    if i < 0
      i = s.uris.length
      s.uris.push_copy(uri)
      s.paths.push_copy(tidy(_path_of(uri) ?? uri))
      s.open.push(true)
    end
    s.open[i] = true
    _keep_text(s.texts[i], _text(p, "textDocument.text"))
  when "textDocument/didChange"
    # The server asks for whole texts.
    changes = _list(p, "contentChanges")
    return false if i < 0 or not s.open[i] or changes.empty?

    _keep_text(s.texts[i], _text(changes[-1], "text"))
  when "textDocument/didClose"
    return false if i < 0

    s.open[i] = false
    s.texts[i].clear
  else return false if method != "textDocument/didSave" and method != "workspace/didChangeWatchedFiles"
  end
  s.now[0].stale = true
  true
end

def _keep_text(to: Byte[], text: String)
  to.clear
  for i in 0...text.bytesize
    to.push(text.byte(i).to_byte)
  end
end

def _watch
  every = Json.Hash({"globPattern": Json.String("**/*.zs")})
  one = {
    "id": Json.String("files"),
    "method": Json.String("workspace/didChangeWatchedFiles"),
    "registerOptions": Json.Hash({"watchers": Json.Array([every])})
  }
  _write(
    Json.Hash(
      {
        "jsonrpc": Json.String("2.0"),
        "id": Json.String("watch"),
        "method": Json.String("client/registerCapability"),
        "params": Json.Hash({"registrations": Json.Array([Json.Hash(one)])})
  }
  )
  )
end

# Looks at an open file, once for each change.
def _look_at(t: Moment, uri: String)
  path = t.paths.get(uri)
  return if path == nil or t.places.has_key(uri) or t.broken.has_key(uri)

  try
    t.looks.push(look(path, t.own, t.edited))
    t.places[uri] = t.looks.length - 1
  catch e
    System.warn("zeus: #{uri}: #{e}")
    t.broken[uri] = true
  end
end

# Shows the errors of the open files, and of what they import.
def _say_errors(s: Server, t: Moment)
  let all: Hash<String, Json[]> = {}
  let none: Json[] = []
  files = no_files()
  for i in 0...s.uris.length
    next unless s.open[i]

    all[s.uris[i]] = none.slice(0) unless all.has_key(s.uris[i])
    n = t.places.get(s.uris[i], -1)
    next if n < 0

    l = t.looks[n]
    for d in l.diags
      spot = spot_of(l.src, files, Span.new(d.start, d.stop))
      uri = _uri(s, files.paths[spot.file])
      list = all.get(uri) ?? []
      one = _error(d, spot)
      # Two files can import the one that has the error.
      text = JSON.stringify(one)
      all[uri] = list + [one] unless list.any? { |o| JSON.stringify(o) == text }
    end
  end
  for uri in s.said
    all[uri] = none.slice(0) unless all.has_key(uri)
  end
  s.said.clear
  for uri in all.keys.sort
    list = all.get(uri) ?? []
    s.said.push_copy(uri) unless list.empty?
    _tell(
      "textDocument/publishDiagnostics",
      Json.Hash({"uri": Json.String(uri), "diagnostics": Json.Array(list)})
    )
  end
end

# ---- what the editor asks ---------------------------------------------------

def _ok(value: Json) -> Reply
  Reply.new(value, 0, "")
end

def _answer(s: Server, t: Moment, method: String, p: Json, uri: String) -> Reply
  case method
  when "initialize" then return _ok(_start_with(s, p))
  when "shutdown"
    s.now[0].stopped = true
    return _ok(Json.Null)
  end
  unknown = Reply.new(Json.Null, _UNKNOWN, "there is no `#{method}`")
  n = t.places.get(uri, -1)
  if n < 0
    return _ok(Json.Null) if method.starts_with?("textDocument/")

    return unknown
  end
  l = t.looks[n]
  files = no_files()
  at = offset_of(l.src, _place(p, "position"))
  use = name_use_at(l.uses, at)
  # Where the name is declared, if a program does it.
  let to: Span? = nil
  to = l.uses[use].to if use >= 0 and l.uses[use].to.stop > 0
  case method
  when "textDocument/hover"
    return _ok(Json.Null) if use < 0

    u = l.uses[use]
    return _ok(Json.Hash({"contents": _markdown(hover_text(l, u)), "range": _range(range_of(l.src, u.at))}))
  when "textDocument/definition"
    there = definition(l, at)
    return _ok(Json.Null) if there == nil

    return _ok(_location_of(s, files, spot_of(l.src, files, there)))
  when "textDocument/documentSymbol" then return _ok(Json.Array(_symbols(l)))
  when "textDocument/semanticTokens/full" then return _ok(Json.Hash({"data": Json.Array(_color_numbers(l))}))
  when "textDocument/formatting"
    changes = layout_change(source_text(l.src, 0))
    return _ok(Json.Null) if changes == nil

    return _ok(Json.Array(changes.map { |c| _line_edit(c) }))
  when "textDocument/codeAction"
    from = offset_of(l.src, _place(p, "range.start"))
    return _ok(_corrections(s, files, l, from, offset_of(l.src, _place(p, "range.end"))))
  when "textDocument/documentHighlight"
    return _ok(Json.Null) if to == nil

    here = uses_to(l.uses, to).filter { |u| file_at(l.src, u.at.start) == 0 }
    return _ok(Json.Array(here.map { |u| Json.Hash({"range": _range(range_of(l.src, u.at))}) }))
  when "textDocument/prepareRename"
    return _ok(Json.Null) if to == nil

    return _ok(_range(range_of(l.src, l.uses[use].at)))
  when "textDocument/references", "textDocument/rename"
    decl = declared(l, files, at)
    return _ok(Json.Null) if decl == nil

    return _everywhere(s, t, files, method, p, decl, name_text(l, at))
  when "textDocument/completion" then return _ok(_completion(s, t, l, at))
  when "textDocument/signatureHelp" then return _ok(_signature(s, t, l, at))
  end
  unknown
end

def _start_with(s: Server, p: Json) -> Json
  s.folders.clear
  folders = _list(p, "workspaceFolders").map { |f| _text(f, "uri") }
  folders.push(_text(p, "rootUri"))
  for uri in folders
    path = _path_of(uri)
    next if path == nil

    s.folders.push_copy(tidy(path)) unless s.folders.includes?(tidy(path))
  end
  s.now[0].watches = _true?(_get(p, "capabilities.workspace.didChangeWatchedFiles.dynamicRegistration"))
  yes = Json.Bool(true)
  legend = {"tokenTypes": _texts(color_names()), "tokenModifiers": _texts("")}
  can = {
    "textDocumentSync": Json.Hash({"openClose": yes, "change": Json.Int(1), "save": yes}),
    "hoverProvider": yes,
    "definitionProvider": yes,
    "referencesProvider": yes,
    "documentHighlightProvider": yes,
    "documentSymbolProvider": yes,
    "documentFormattingProvider": yes,
    "codeActionProvider": Json.Hash({"codeActionKinds": _texts("quickfix")}),
    "renameProvider": Json.Hash({"prepareProvider": yes}),
    "completionProvider": Json.Hash({"triggerCharacters": _texts(". @")}),
    "signatureHelpProvider": Json.Hash({"triggerCharacters": _texts("( ,")}),
    "semanticTokensProvider": Json.Hash({"legend": Json.Hash(legend), "full": yes})
  }
  me = {"name": Json.String("zeus"), "version": Json.String(VERSION)}
  Json.Hash({"capabilities": Json.Hash(can), "serverInfo": Json.Hash(me)})
end

def _texts(words: String) -> Json
  Json.Array(words.split(" ").filter { |w| w != "" }.map { |w| Json.String(w) })
end

# The files that may use a name: those of the folders, and the open ones.
def _every_file(s: Server) -> String[]
  temp = "#{getenv("TMPDIR") ?? "/tmp"}/zeus-#{any_name()}"
  mkdir_p(temp)
  let all: String[] = []
  for folder in s.folders
    for path in zeus_files(temp, folder)
      all.push(path)
    end
  end
  System.status(["rm", "-rf", temp])
  for i in 0...s.uris.length
    all.push(s.paths[i]) if s.open[i]
  end
  let seen: Hash<String, Bool> = {}
  for path in all
    seen[path] = true
  end
  seen.keys.sort_by { |p| p.replace("/", "\u{1}") }
end

def _everywhere(
  s: Server,
  t: Moment,
  files: Files,
  method: String,
  p: Json,
  decl: InFile,
  name: String
) -> Reply
  roots = _every_file(s)
  if method == "textDocument/references"
    with = true
    match _get(p, "context.includeDeclaration")
      Json.Bool(b) => with = b,
      _ => begin
      end
    end
    all = everywhere(files, decl, name, roots, s.own, t.edited)
    spots = all.spots.filter { |o| with or o != decl }
    return _ok(Json.Array(spots.map { |o| _location_of(s, files, o) }))
  end
  new = _text(p, "newName")
  let spots: InFile[] = []
  try
    spots = renamed(files, decl, name, new, roots, s.own, t.edited)
  catch e
    return Reply.new(Json.Null, _REFUSED, e)
  end
  let changes: Hash<String, Json> = {}
  for first in spots
    uri = _uri(s, files.paths[first.file])
    next if changes.has_key(uri)

    edits = spots.filter { |o| o.file == first.file }.map { |o| _edit(o.range, new) }
    changes[uri] = Json.Array(edits)
  end
  _ok(Json.Hash({"changes": Json.Hash(changes)}))
end

def _completion(s: Server, t: Moment, l: Look, at: Int) -> Json
  done = complete(l.src.files[0].path, s.own, t.edited, at)
  return Json.Null if done == nil

  range = range_of(l.src, Span.new(done.start, at))
  let out: Json[] = []
  for i in 0...done.offers.length
    o = done.offers[i]
    one = {
      "label": Json.String(o.name),
      "kind": Json.Int(_completion_kind(o.kind)),
      # The closest names first, and not in the order of the alphabet.
      "sortText": Json.String(i.to_s.lpad(5, "0")),
      "textEdit": _edit(range, o.name)
    }
    one["detail"] = Json.String(o.shows) if o.shows != o.name
    one["documentation"] = _markdown(done.said[i]) unless done.said[i].empty?
    out.push(Json.Hash(one))
  end
  Json.Array(out)
end

def _signature(s: Server, t: Moment, l: Look, at: Int) -> Json
  found = signature_at(l.src.files[0].path, s.own, t.edited, at)
  return Json.Null if found == nil

  one = {
    "label": Json.String(found.label),
    "documentation": _markdown(found.text),
    "parameters": Json.Array(found.params.map { |p| Json.Hash({"label": Json.String(p)}) })
  }
  Json.Hash(
    {
      "signatures": Json.Array([Json.Hash(one)]),
      "activeSignature": Json.Int(0),
      "activeParameter": Json.Int(found.current)
  }
  )
end

# The corrections of the errors between two places.
def _corrections(s: Server, files: Files, l: Look, from: Int, to: Int) -> Json
  let out: Json[] = []
  for d in l.diags
    fix = d.fix
    next if fix == nil or d.start > to or from > d.stop

    spot = spot_of(l.src, files, Span.new(fix.start, fix.stop))
    new = ""
    new = fix.text.lines[0] unless fix.text.empty?
    title = "Write `#{new}`"
    title = "Add `#{new}`" if fix.start == fix.stop
    title = "Remove this" if new.empty?
    changes = {_uri(s, files.paths[spot.file]): Json.Array([_edit(spot.range, fix.text)])}
    out.push(
      Json.Hash(
        {
          "title": Json.String(title),
          "kind": Json.String("quickfix"),
          "diagnostics": Json.Array([_error(d, spot_of(l.src, files, Span.new(d.start, d.stop)))]),
          "isPreferred": Json.Bool(fix.safe),
          "edit": Json.Hash({"changes": Json.Hash(changes)})
    }
    )
    )
  end
  Json.Array(out)
end

# ---- in the words of the protocol -------------------------------------------

def _point(p: Position) -> Json
  Json.Hash({"line": Json.Int(p.line), "character": Json.Int(p.column)})
end

def _range(r: Range) -> Json
  Json.Hash({"start": _point(r.from), "end": _point(r.to)})
end

def _location_of(s: Server, files: Files, spot: InFile) -> Json
  Json.Hash({"uri": Json.String(_uri(s, files.paths[spot.file])), "range": _range(spot.range)})
end

def _edit(range: Range, new: String) -> Json
  Json.Hash({"range": _range(range), "newText": Json.String(new)})
end

def _line_edit(c: LineChange) -> Json
  _edit(Range.new(Position.new(c.first, 0), Position.new(c.last, 0)), c.text)
end

def _markdown(text: String) -> Json
  Json.Hash({"kind": Json.String("markdown"), "value": Json.String(text)})
end

def _error(d: Diag, spot: InFile) -> Json
  text = d.message
  help = d.help
  text = "#{text}\n#{help}" if help != nil
  page = "https://zeus.solisoft.net/docs/errors##{d.code.downcase}"
  Json.Hash(
    {
      "range": _range(spot.range),
      "severity": Json.Int(1),
      "code": Json.String(d.code),
      "codeDescription": Json.Hash({"href": Json.String(page)}),
      "source": Json.String("zeus"),
      "message": Json.String(text)
  }
  )
end

# The outline of the file: a struct holds its fields and its methods.
def _symbols(l: Look) -> Json[]
  let out: Json[] = []
  all = entries(l)
  i = 0
  while i < all.length
    first = i + 1
    i = first + all[i].inside
    let inside: Json[] = []
    for e in all.slice(first, i)
      inside.push(_symbol(e, range_of(l.src, e.whole), range_of(l.src, e.at), []))
    end
    e = all[first - 1]
    out.push(_symbol(e, range_of(l.src, e.whole), range_of(l.src, e.at), inside))
  end
  out
end

def _symbol(e: Entry, whole: Range, at: Range, inside: Json[]) -> Json
  kind = case e.kind
  when NameKind.Method then 6
  when NameKind.Field then 8
  when NameKind.Enum then 10
  when NameKind.Constant then 14
  when NameKind.Variant then 22
  when NameKind.Struct then 23
  else 12
  end
  Json.Hash(
    {
      "name": Json.String(e.name),
      "detail": Json.String(e.detail),
      "kind": Json.Int(kind),
      "range": _range(whole),
      "selectionRange": _range(at),
      "children": Json.Array(inside)
  }
  )
end

def _completion_kind(kind: NameKind) -> Int
  case kind
  when NameKind.Method then 2
  when NameKind.Function, NameKind.Known then 3
  when NameKind.Field then 5
  when NameKind.Variable, NameKind.Parameter then 6
  when NameKind.KnownType then 7
  when NameKind.Enum then 13
  when NameKind.Keyword then 14
  when NameKind.Variant then 20
  when NameKind.Constant then 21
  when NameKind.Struct then 22
  else 25
  end
end

# Five numbers for each word: its place after the one before, its length, its
# color, and nothing more.
def _color_numbers(l: Look) -> Json[]
  let out: Json[] = []
  line = 0
  column = 0
  text = l.src.text
  for c in colors_of(l)
    # A word cannot go over the end of a line.
    start = c.at.start
    while start < c.at.stop
      stop = [line_end(text, start, c.at.stop) + 1, c.at.stop].min
      last = stop
      while last > start and (text.byte(last - 1) == 10 or text.byte(last - 1) == 13)
        last -= 1
      end
      if last > start
        at = position(l.src, start)
        before = 0
        before = column if at.line == line
        out.push(Json.Int(at.line - line))
        out.push(Json.Int(at.column - before))
        out.push(Json.Int(utf16_length(text.byteslice(start, last - start))))
        out.push(Json.Int(c.color))
        out.push(Json.Int(0))
        line = at.line
        column = at.column
      end
      start = stop
    end
  end
  out
end

# ---- paths ------------------------------------------------------------------

def _path_of(uri: String) -> String?
  return nil unless uri.starts_with?("file://")

  i = 7
  while i < uri.bytesize and uri.byte(i) != 47
    i += 1
  end
  return nil if i == uri.bytesize

  let out: Byte[] = []
  while i < uri.bytesize
    b = uri.byte(i)
    if b == 37
      return nil if i + 2 >= uri.bytesize or not _hex?(uri.byte(i + 1)) or not _hex?(uri.byte(i + 2))

      b = uri.byteslice(i + 1, 2).to_i(16)
      i += 2
    end
    out.push(b.to_byte)
    i += 1
  end
  path = out.to_s
  return nil unless utf8?(path)

  # `/C:/folder`
  drive = path.bytesize > 2 and path.byte(2) == 58 and getenv("OS") == "Windows_NT"
  return path.byteslice(1, path.bytesize - 1) if drive

  path
end

def _hex?(c: Int) -> Bool
  c >= 48 and c <= 57 or c >= 65 and c <= 70 or c >= 97 and c <= 102
end

# The address of a file, as the editor wrote it if it is open.
def _uri(s: Server, path: String) -> String
  for i in 0...s.uris.length
    return s.uris[i] if s.open[i] and s.paths[i] == path
  end
  out = "file:///"
  out = "file://" if path.starts_with?("/")
  let bytes: Byte[] = []
  slashes = slashed(path)
  for i in 0...slashes.bytesize
    c = slashes.byte(i)
    if _plain?(c)
      bytes.push(c.to_byte)
    else
      for x in "%#{c.to_s(16).upcase.lpad(2, "0")}".bytes
        bytes.push(x)
      end
    end
  end
  out + bytes.to_s
end

def _plain?(c: Int) -> Bool
  return true if c >= 48 and c <= 58 or c >= 65 and c <= 90 or c >= 97 and c <= 122

  c == 47 or c == 45 or c == 95 or c == 46 or c == 126
end
