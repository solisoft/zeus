# The router of Kemal without the network, as in iyi's `webapp` sample: it prints
# its routes, then answers one request.
struct Context
  getter method : String
  getter path : String

  def initialize(@method : String, @path : String)
  end
end

def into_body(text : String) : String
  text
end

def into_body(number : Int32) : String
  number.to_s
end

def into_body(nothing : Nil) : String
  ""
end

alias Handler = Context -> String

enum When
  Before
  After
end

record Route, method : String, path : String, handler : Handler
record Filter, kind : When, method : String, path : String, handler : Handler

def join_paths(a : String, b : String) : String
  left = a.chomp('/')
  right = b.lchop('/')
  return "/#{right}" if left.empty?
  return left if right.empty?
  "#{left}/#{right}"
end

class Router
  getter prefix : String
  getter routes = [] of Route
  getter filters = [] of Filter
  getter mounts = [] of {String, Router}

  def initialize(@prefix = "")
  end

  {% for method in %w(get post) %}
    def {{method.id}}(path : String, &block : Context -> _)
      handler = Handler.new { |env| into_body(block.call(env)) }
      @routes << Route.new({{method.upcase}}, path, handler)
    end
  {% end %}

  def before(path : String, &block : Context -> _)
    handler = Handler.new { |env| into_body(block.call(env)) }
    @filters << Filter.new(When::Before, "ALL", path, handler)
  end

  def namespace(path : String, &)
    sub = Router.new
    yield sub
    mount path, sub
  end

  def mount(path : String, sub : Router)
    @mounts << {path, sub}
  end

  def list(base = "") : Array({String, String})
    full = join_paths(base, prefix)
    out = routes.map { |route| {route.method, join_paths(full, route.path)} }
    mounts.each { |path, sub| out.concat sub.list(join_paths(full, path)) }
    out
  end

  def filters_for(kind : When, ctx : Context) : Int32
    filters.count do |filter|
      next false if filter.kind != kind
      next false if filter.method != "ALL" && filter.method != ctx.method
      scoped = join_paths(prefix, filter.path)
      filter.path == "*" || ctx.path == scoped || ctx.path.starts_with?("#{scoped}/")
    end
  end

  def dispatch(ctx : Context) : String
    before, after = filters_for(:before, ctx), filters_for(:after, ctx)
    body = ""
    routes.each do |route|
      if route.method == ctx.method && join_paths(prefix, route.path) == ctx.path
        body = route.handler.call(ctx)
      end
    end
    mounts.each { |_, sub| body = sub.dispatch(ctx) if body.empty? }
    "#{before}|#{body}|#{after}"
  end
end

app = Router.new
app.before("*") { |_| nil }
app.get("/") { |_| "home" }
app.get("/users") { |_| "all users" }
app.post("/users") { |_| "created" }
app.get("/count") { |_| 42 }

users = Router.new
users.get("/") { |_| "users index" }
users.namespace "/admin" do |admin|
  admin.get("/dashboard") { |_| "dashboard" }
end
app.mount "/v1", users

app.list.each { |method, path| puts "#{method} #{path}" }
puts app.dispatch(Context.new("GET", "/count"))
puts "edit 0"
