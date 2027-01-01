// The router of Kemal without the network, as in iyi's `webapp` sample: it
// prints its routes, then answers one request.
package main

import (
	"fmt"
	"strconv"
	"strings"
)

type Context struct {
	method string
	path   string
}

type IntoBody interface {
	IntoBody() string
}

type Text string

func (t Text) IntoBody() string { return string(t) }

type Number int

func (n Number) IntoBody() string { return strconv.Itoa(int(n)) }

type Nothing struct{}

func (Nothing) IntoBody() string { return "" }

type Handler func(Context) IntoBody

type Route struct {
	method  string
	path    string
	handler Handler
}

type Filter struct {
	kind    string
	method  string
	path    string
	handler Handler
}

type Mount struct {
	path   string
	router *Router
}

type Router struct {
	prefix  string
	routes  []Route
	filters []Filter
	mounts  []Mount
}

func (r *Router) get(path string, handler Handler) {
	r.routes = append(r.routes, Route{"GET", path, handler})
}

func (r *Router) post(path string, handler Handler) {
	r.routes = append(r.routes, Route{"POST", path, handler})
}

func (r *Router) before(path string, handler Handler) {
	r.filters = append(r.filters, Filter{"before", "ALL", path, handler})
}

func (r *Router) namespace(path string, fill func(*Router)) {
	sub := &Router{}
	fill(sub)
	r.mount(path, sub)
}

func (r *Router) mount(path string, sub *Router) {
	r.mounts = append(r.mounts, Mount{path, sub})
}

func joinPaths(a, b string) string {
	a = strings.TrimSuffix(a, "/")
	b = strings.TrimPrefix(b, "/")
	if a == "" {
		return "/" + b
	}
	if b == "" {
		return a
	}
	return a + "/" + b
}

func (r *Router) list(base string) [][2]string {
	full := joinPaths(base, r.prefix)
	var out [][2]string
	for _, route := range r.routes {
		out = append(out, [2]string{route.method, joinPaths(full, route.path)})
	}
	for _, sub := range r.mounts {
		out = append(out, sub.router.list(joinPaths(full, sub.path))...)
	}
	return out
}

func (r *Router) filtersFor(kind string, ctx Context) int {
	count := 0
	for _, filter := range r.filters {
		if filter.kind != kind || filter.method != "ALL" && filter.method != ctx.method {
			continue
		}
		scoped := joinPaths(r.prefix, filter.path)
		if filter.path == "*" || ctx.path == scoped || strings.HasPrefix(ctx.path, scoped+"/") {
			count++
		}
	}
	return count
}

func (r *Router) dispatch(ctx Context) string {
	before, after := r.filtersFor("before", ctx), r.filtersFor("after", ctx)
	body := ""
	for _, route := range r.routes {
		if route.method == ctx.method && joinPaths(r.prefix, route.path) == ctx.path {
			body = route.handler(ctx).IntoBody()
		}
	}
	for _, sub := range r.mounts {
		if body == "" {
			body = sub.router.dispatch(ctx)
		}
	}
	return fmt.Sprintf("%d|%s|%d", before, body, after)
}

func main() {
	app := &Router{}
	app.before("*", func(Context) IntoBody { return Nothing{} })
	app.get("/", func(Context) IntoBody { return Text("home") })
	app.get("/users", func(Context) IntoBody { return Text("all users") })
	app.post("/users", func(Context) IntoBody { return Text("created") })
	app.get("/count", func(Context) IntoBody { return Number(42) })
	users := &Router{}
	users.get("/", func(Context) IntoBody { return Text("users index") })
	users.namespace("/admin", func(admin *Router) {
		admin.get("/dashboard", func(Context) IntoBody { return Text("dashboard") })
	})
	app.mount("/v1", users)
	for _, route := range app.list("") {
		fmt.Println(route[0], route[1])
	}
	fmt.Println(app.dispatch(Context{"GET", "/count"}))
	fmt.Println("edit 0")
}
