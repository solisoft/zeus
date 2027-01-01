# The same routes as in `router/`, with Kemal: a real web server.
require "kemal"

before_all do |env|
  nil
end

get "/" do |env|
  "home"
end

get "/users" do |env|
  "all users"
end

post "/users" do |env|
  "created"
end

get "/count" do |env|
  42.to_s
end

users = Kemal::Router.new
users.get "/" do |env|
  "users index"
end
users.namespace "/admin" do
  get "/dashboard" do |env|
    "dashboard"
  end
end
mount "/v1", users

get "/edit" do |env|
  "edit 0"
end

Kemal.config.host_binding = "127.0.0.1"
Kemal.run ENV["PORT"].to_i
