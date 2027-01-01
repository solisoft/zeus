// The same routes as in `router/`, with the web server of Go.
package main

import (
	"fmt"
	"log"
	"net/http"
	"os"
)

func text(body string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body) }
}

func main() {
	app := http.NewServeMux()
	app.HandleFunc("GET /{$}", text("home"))
	app.HandleFunc("GET /users", text("all users"))
	app.HandleFunc("POST /users", text("created"))
	app.HandleFunc("GET /count", func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, 42) })
	users := http.NewServeMux()
	users.HandleFunc("GET /{$}", text("users index"))
	users.HandleFunc("GET /admin/dashboard", text("dashboard"))
	app.Handle("/v1/", http.StripPrefix("/v1", users))
	app.HandleFunc("GET /edit", text("edit 0"))
	before := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { app.ServeHTTP(w, r) })
	log.Fatal(http.ListenAndServe("127.0.0.1:"+os.Getenv("PORT"), before))
}
