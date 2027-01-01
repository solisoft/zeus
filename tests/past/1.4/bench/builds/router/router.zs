# The router of Kemal without the network, as in iyi's `webapp` sample: it prints
# its routes, then answers one request. A block is not a value in Zeus, so each
# route names its handler in an enum.
enum Body
  Text(text: String)
  Number(number: Int)
  Nothing

  def into_body -> String
    match self
      Body.Text(text) => text,
      Body.Number(number) => number.to_s,
      Body.Nothing => "",
    end
  end
end

enum Handler
  Home
  Users
  Created
  Count
  Index
  Dashboard
end

enum When
  Before
  After
end

struct Context
  method: String
  path: String
end

struct Route
  method: String
  path: String
  handler: Handler
end

struct Filter
  kind: When
  method: String
  path: String
end

struct Mount
  path: String
  router: Int
end

struct Router
  prefix: String
  routes: Route[]
  filters: Filter[]
  mounts: Mount[]
end

def answer(handler: Handler, ctx: Context) -> Body
  match handler
    Handler.Home => Body.Text("home"),
    Handler.Users => Body.Text("all users"),
    Handler.Created => Body.Text("created"),
    Handler.Count => Body.Number(42),
    Handler.Index => Body.Text("users index"),
    Handler.Dashboard => Body.Text("dashboard"),
  end
end

def new_router(prefix: String) -> Router
  Router.new(prefix, [], [], [])
end

def join_paths(a: String, b: String) -> String
  left = a.delete_suffix("/")
  right = b.delete_prefix("/")
  return "/#{right}" if left.empty?
  return left if right.empty?

  "#{left}/#{right}"
end

def list_routes(all: Router[], id: Int, base: String, out: String[])
  full = join_paths(base, all[id].prefix)
  for route in all[id].routes
    out.push("#{route.method} #{join_paths(full, route.path)}")
  end
  for sub in all[id].mounts
    list_routes(all, sub.router, join_paths(full, sub.path), out)
  end
end

def filters_for(router: Router, ctx: Context, kind: When) -> Int
  count = 0
  for filter in router.filters
    next if filter.kind != kind
    next if filter.method != "ALL" and filter.method != ctx.method

    scoped = join_paths(router.prefix, filter.path)
    matches = filter.path == "*" or ctx.path == scoped or ctx.path.starts_with?("#{scoped}/")
    count += 1 if matches
  end
  count
end

def dispatch(all: Router[], id: Int, ctx: Context) -> String
  router = all[id]
  before = filters_for(router, ctx, When.Before)
  after = filters_for(router, ctx, When.After)
  body = ""
  for route in router.routes
    if route.method == ctx.method and join_paths(router.prefix, route.path) == ctx.path
      body = answer(route.handler, ctx).into_body
    end
  end
  for sub in router.mounts
    body = dispatch(all, sub.router, ctx) if body.empty?
  end
  "#{before}|#{body}|#{after}"
end

const APP = 0
const USERS = 1
const ADMIN = 2

all = [new_router(""), new_router(""), new_router("")]
all[APP].filters.push(Filter.new(When.Before, "ALL", "*"))
all[APP].routes.push(Route.new("GET", "/", Handler.Home))
all[APP].routes.push(Route.new("GET", "/users", Handler.Users))
all[APP].routes.push(Route.new("POST", "/users", Handler.Created))
all[APP].routes.push(Route.new("GET", "/count", Handler.Count))
all[USERS].routes.push(Route.new("GET", "/", Handler.Index))
all[ADMIN].routes.push(Route.new("GET", "/dashboard", Handler.Dashboard))
all[USERS].mounts.push(Mount.new("/admin", ADMIN))
all[APP].mounts.push(Mount.new("/v1", USERS))

let lines: String[] = []
list_routes(all, APP, "", lines)
lines.each { |line| print(line) }
print(dispatch(all, APP, Context.new("GET", "/count")))
print("edit 0")
