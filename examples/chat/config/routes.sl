get("/", "chat#index", name: "root")
post("/answers", "chat#answer")
