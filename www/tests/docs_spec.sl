describe("the documentation") do
  test("shows every page of the menu") do
    for page in Pages.list()
      response = get(Pages.path(page[0]))
      assert_eq(res_status(response), 200)
      assert_contains(res_body(response), "aria-current=\"page\">#{html_escape(page[1])}</a>")
    end
  end

  test("indexes every page and the individual methods, with working anchors") do
    response = get("/search-index")
    assert_eq(res_status(response), 200)
    rows = JSON.parse(res_body(response))
    paths = rows.map { |row| row[2] }
    assert_eq(paths.length, paths.uniq.length)
    for page in Pages.list()
      assert(paths.includes?(Pages.path(page[0])))
    end
    for url in ["/docs/api#array-sort", "/docs/api#string-split", "/docs/errors#e0218"]
      assert(paths.includes?(url))
      pair = url.split("#")
      assert_contains(res_body(get(pair[0])), "id=\"#{pair[1]}\"")
    end
    assert_contains(res_body(get("/docs/api")), "Array.sort_by")
    assert_contains(res_body(get("/")), "js/docs.js")
  end

  test("serves the playground examples and their matching WebAssembly") do
    body = res_body(get("/docs/playground"))
    assert_contains(body, "js/playground.js")
    assert_contains(body, "js/zeus/playground.js")
    assert_eq(body.scan("class=\"code zeus\"").length, 3)
    assert_eq(res_header(get("/js/zeus/playground.wasm"), "content-type"), "application/wasm")
  end

  test("shows the medians of the published native benchmark samples") do
    body = res_body(get("/docs/benchmarks"))
    assert_contains(body, "js/benchmarks.js")
    for source in ["dot.c", "dot.zs", "compare/dot.rs", "compare/dot.blood"]
      assert_contains(body, "https://github.com/solisoft/zeus/blob/main/bench/#{source}")
    end
    assert_contains(body, "href=\"/benchmarks.json\"")
    data = JSON.parse(slurp("public/benchmarks.json"))
    for name in ["fib", "sieve", "dot", "mandel"]
      for lang in ["C", "Rust", "Blood", "Zeus"]
        values = data["samples_ms"][name][lang].sort
        assert_eq(values.length, 8)
        median = (values[3] + values[4]) / 2.0
        assert_contains(body, ">#{median.round(2)}</td>")
      end
    end
  end

  test("reports the median HTTP throughput for each server and worker mode") do
    body = res_body(get("/docs/benchmarks"))
    assert_contains(body, "href=\"/http-worker-io.json\"")
    data = JSON.parse(slurp("public/http-worker-io.json"))
    assert_eq(data["samples"].length, 27)
    for path in ["/health", "/total", "/risk"]
      for app in ["Blood", "Soli+Zeus", "Soli+Zeus-IO"]
        rows = data["samples"].filter { |row| row["path"] == path && row["app"] == app }
        assert_eq(rows.length, 3)
        values = rows.map { |row| row["rps"] }.sort
        assert_contains(body, ">#{values[1].round.to_i}</td>")
      end
    end
  end

  test("shows the best build times of the published samples") do
    body = res_body(get("/docs/benchmarks"))
    assert_contains(body, "href=\"/lines-benchmarks.json\"")
    data = JSON.parse(slurp("public/lines-benchmarks.json"))
    for how in ["check", "debug", "edited", "optimised"]
      for tool in ["zeus-1.4.1", "zeus", "in-zeus", "rust", "rust-16"]
        runs = data["runs"].filter { |row| row["how"] == how && row["tool"] == tool }
        assert_eq(runs.length, 2)
        tenths = (runs.map { |row| row["seconds"] }.min * 10).round.to_i
        assert_contains(body, ">#{(tenths / 10).floor.to_i}.#{tenths % 10} s</td>")
      end
    end
  end

  test("publishes the small app memory samples") do
    body = res_body(get("/docs/benchmarks"))
    assert_contains(body, "href=\"/http-memory.json\"")
    data = JSON.parse(slurp("public/http-memory.json"))
    assert_eq(data["samples"].length, 24)
  end

  test("has a section for every link between its pages") do
    bodies = {}
    for page in Pages.list()
      bodies[Pages.path(page[0])] = res_body(get(Pages.path(page[0])))
    end
    for post in Posts.list()
      bodies[Posts.path(post["slug"])] = res_body(get(Posts.path(post["slug"])))
    end
    checked = 0
    for path in bodies.keys
      for link in bodies[path].scan("href=\"[^\"#]*#[^\"]+")
        target = link.replace("href=\"", "").split("#")
        next if target[0].starts_with?("http")

        body = target[0] == "" ? bodies[path] : bodies[target[0]].to_s
        assert(body.includes?("id=\"#{target[1]}\""), "#{path} links to #{target.join("#")}")
        checked += 1
      end
    end
    assert_gt(checked, 40)
  end

  test("answers 404, with the menu, for a page that does not exist") do
    for slug in ["nope", "..%2Fsoli", "overview.md"]
      response = get("/docs/#{slug}")
      assert_eq(res_status(response), 404)
      assert_contains(res_body(response), "There is no such page")
    end
  end

  # Soli swaps the body when a link is followed, and runs its scripts again: a
  # menu opened by a script was closed on the second page.
  test("shows the menu without a script") do
    body = res_body(get("/docs/memory"))
    menu = body.substring(body.index_of("<nav class=\"menu\""), body.index_of("<main"))
    assert_contains(menu, "</details>\n      <div class=\"pages\">")
    assert_not(menu.includes?("<script"))
    assert_not(body.includes?("matchMedia"))
  end

  # content/overview.md is cut in blocks for the front page: moving its first
  # paragraph, its program or what follows would leave a hole there.
  test("opens on the program of the overview, its output and what they show") do
    body = res_body(get("/"))
    storm = body.substring(body.index_of("<div class=\"storm\""), body.index_of("<div class=\"sections\">"))
    assert_contains(storm, "<h1>Zeus</h1>")
    assert_contains(storm, "Write like Ruby. Run at native speed.")
    assert_contains(storm, "class=\"button\" href=\"/docs/playground\"")
    assert_eq(storm.scan("<strong>[0-9.]+×</strong>").length, 3)
    assert_eq(body.scan("class=\"host-panel\"").length, 5)
    for slug in ["ruby", "python", "soli", "browser", "c"]
      assert_eq(body.scan("id=\"host-#{slug}\"").length, 1)
    end
    assert_eq(storm.scan("freed here").length, 1)
    assert_contains(storm, "<figure class=\"code output\">")
    assert_contains(storm, "The shaded lines run in an <code>arena</code>")
    assert_contains(body, "<div class=\"sections\"><h2")
  end

  test("highlights the five host examples on the home page") do
    panels = res_body(get("/")).split("<div class=\"host-panel\">").drop(1)
    assert_eq(panels.length, 5)
    for lang, i in ["ruby", "python", "soli", "javascript", "c"]
      code = panels[i].split("</figure>")[0]
      assert_contains(code, "<figure class=\"code #{lang}\">")
      assert_contains(code, "<span class=\"f\">")
      assert_contains(code, "<span class=\"n\">2</span>")
      assert_contains(code, "<span class=\"s\">")
    end
    assert_contains(panels[4], "&lt;stdio.h&gt;")
    assert_contains(panels[4], "&amp;ok")
  end

  test("calls every page by one of the names of Zeus") do
    front = res_body(get("/"))
    for page in Pages.list().drop(1)
      name = Pages.divine_name(page[0])
      assert_contains(res_body(get(Pages.path(page[0]))), "</span> Zeus #{name[1]}, #{name[2]}</p>")
      assert_contains(front, "<span>#{name[1]}, #{name[2]}</span>")
    end
  end

  test("puts the demos in their pages, with the files they load") do
    for sample in [["browser", ["water"]], ["demos", [
      "temple",
      "network",
      "storm",
      "scribe",
      "dust",
      "water"
    ]]]
      body = res_body(get("/docs/#{sample[0]}"))
      assert_eq(body.scan("data-demo=\"\\w+").map(&{ |part|
        part.split("\"")[1]
      }), sample[1])
      assert_eq(body.scan("js/demos\\.js").length, 1)
      assert_not(body.includes?("<!-- demo"))
      for file in body.scan("data-(?:scene|zeus|plain|picture)=\"[^\"]+")
        assert_eq(res_status(get(file.split("\"")[1])), 200)
      end
    end
    assert_not(res_body(get("/docs/memory")).includes?("js/demos.js"))
    assert_eq(res_header(get("/js/zeus/network.wasm"), "content-type"), "application/wasm")
  end

  test("shows the engraving and serves one shade for each pixel") do
    body = res_body(get("/docs/soli"))
    assert_contains(body, "data-engraving=")
    assert_contains(body, "js/engraving.js")
    assert_eq(res_header(get("/js/zeus/engraving.wasm"), "content-type"), "application/wasm")
    response = get("/engraving")
    assert_eq(res_status(response), 200)
    result = JSON.parse(res_body(response))
    assert_eq(result["available"], File.exists("native/engraving.json"))
    if result["available"]
      assert_eq(Bytes.from_base64(result["ink"]).length, 420 * 260)
      assert(result["ms"] >= 0)
    end
  end

  test("pairs every demo with a Soli call and its Zeus source") do
    for page in ["soli", "demos"]
      body = res_body(get("/docs/#{page}"))
      blocks = body.split("<details class=\"demo-source\">")
      assert_eq(blocks.length - 1, page == "soli" ? 8 : 6)
      for i in 1 ... blocks.length
        assert_contains(blocks[i - 1], "<figure class=\"code soli\">")
        assert_contains(blocks[i].split("</details>")[0], "<figure class=\"code zeus\">")
      end
    end
  end

  test("replays the six animations on fixed inputs") do
    assert_eq(res_status(get("/compare/unknown")), 404)
    for name in Demos.names()
      response = get("/compare/#{name}")
      assert_eq(res_status(response), 200)
      data = JSON.parse(res_body(response))
      if data["available"]
        assert(data["ms"] >= 0)
        assert_gt(data["values"].length, 0)
      end
    end
  end

  test("keeps the workshop inputs bounded and the answers reproducible") do
    assert_eq(res_body(get("/docs/soli")).scan("data-kind=").length, 7)
    assert_eq(res_status(get("/workshop/unknown")), 404)
    for kind in ["traffic", "sales", "sheet", "discounts", "search", "similar", "flight"]
      data = JSON.parse(res_body(get("/workshop/#{kind}")))
      assert_gt(data["args"].length, 0)
      if File.exists("native/workshop.json")
        assert_gt(data["values"].length, 0)
        assert_eq(data["values"], data["reference"]) if kind == "traffic"
      end
    end
    assert_eq(Workshop.inputs("flight", {"steps": "999999"})[2], 480)
    assert_eq(Workshop.inputs("sheet", {"percent": "-10"})[3], 10)
  end

  test("shows the island, and the rain of a quarter of a second") do
    body = res_body(get("/docs/demos"))
    assert_eq(body.scan("data-island=").length, 2)
    assert_eq(body.scan("js/island\\.js").length, 1)
    assert_not(body.includes?("<!-- demo"))
    assert_eq(res_header(get("/js/zeus/island.wasm"), "content-type"), "application/wasm")
    response = get("/rain")
    assert_eq(res_status(response), 200)
    result = JSON.parse(res_body(response))
    assert_eq(result.has_key("zeus"), File.exists("native/island.json"))
    if result.has_key("zeus")
      assert(result["soli"]["times"] > 0)
      assert(result["zeus"]["times"] > 0)
    end
  end

  test("lets the same rain fall in Soli and in Zeus") do
    if File.exists("native/island.json")
      island = Zeus.load("island")
      side = 128
      lands = [0, 1].map { |i| Floats.new(side * side) }
      wets = [0, 1].map { |i| Floats.new(side * side) }
      island.rise(lands[0], side, 8)
      island.rise(lands[1], side, 8)
      Rain.fall(lands[0], wets[0], side, 300, 5)
      island.rain(lands[1], wets[1], side, 300, 5)
      far = 0.0
      changed = 0
      fresh = Floats.new(side * side)
      island.rise(fresh, side, 8)
      for i in 0 ... side * side
        gap = (lands[0][i] - lands[1][i]).abs
        far = gap if gap > far
        changed += 1 if lands[0][i] != fresh[i]
      end
      assert(far < 0.0001)
      assert(changed > 1000)
    end
  end

  test("gives the overview one address") do
    response = get("/docs/overview")
    assert_eq(res_status(response), 302)
    assert_eq(res_header(response, "location"), "/")
  end

  # Other sites link to them.
  test("keeps the old addresses") do
    for slug in OLD_PAGES.keys
      response = get("/docs/#{slug}")
      assert_eq(res_status(response), 302)
      target = res_header(response, "location").split("#")
      assert_contains(res_body(get(target[0])), "id=\"#{target[1]}\"")
    end
    tops = ["several-cores", "the-graphics-card", "training-your-own"]
    for slug in MOVED.keys
      body = res_body(get("/docs/#{slug}"))
      assert_eq(body.scan("js/moved\\.js").length, 1)
      for page in MOVED[slug].keys
        assert_contains(body, "&quot;#{page}&quot;:[")
        target = res_body(get("/docs/#{page}"))
        for section in MOVED[slug][page]
          assert_not(body.includes?("id=\"#{section}\""))
          assert(target.includes?("id=\"#{section}\"") || tops.includes?(section), "#{page}##{section}")
        end
      end
    end
  end
end

describe("the blog") do
  test("lists its posts, and each one opens with its date and its charts") do
    list = res_body(get("/blog"))
    assert_contains(list, "aria-current=\"page\">Blog</a>")
    assert_gt(Posts.list().length, 0)
    for post in Posts.list()
      assert_contains(list, "<a href=\"#{Posts.path(post["slug"])}\">#{html_escape(post["title"])}</a>")
      response = get(Posts.path(post["slug"]))
      assert_eq(res_status(response), 200)
      body = res_body(response)
      assert_contains(body, "<title>#{html_escape(post["title"])} · Zeus</title>")
      assert_contains(body, "<h1>#{html_escape(post["title"])}</h1>\n  <p>#{post["date"]}</p>")
      # a chart whose name is wrong would leave its mark there, and nothing to see
      assert_not(body.includes?("<!-- figure"))
      assert_eq(
        body.scan("<figure class=\"(?:plot|four duel|race|race hold|needle)\"").length,
        Posts.source(post["slug"]).scan("<!-- figure").length
      )
    end
  end

  test("opens its list on the newest post, and shows the picture of each one") do
    body = res_body(get("/blog"))
    newest = Posts.list()[0]
    latest = body.split("<article class=\"latest\">")[1].split("</article>")[0]
    assert_contains(latest, "<a class=\"button\" href=\"#{Posts.path(newest["slug"])}\">Read the post</a>")
    assert_contains(latest, "<figure class=\"")
    assert_eq(body.scan("<figure class=\"").length, Posts.list().length)
    # the game that the model won
    assert_eq(body.scan("<circle class=\"stone model").length, 9)
    assert_eq(body.scan("<circle class=\"stone careful\"").length, 8)
    # the four that end the game are the model's, on a diagonal
    struck = body.scan("stone model struck\" cx=\"\\d+\" cy=\"\\d+")
    places = struck.map { |stone| stone.replace("stone model struck\" cx=\"", "").replace("\" cy=\"", " ") }
    assert_eq(places.sort, [
      "100 340",
      "160 280",
      "220 220",
      "280 160"
    ])
  end

  test("races two programs at the speeds of its table") do
    body = res_body(get("/blog/faster-than-ollama"))
    row = Posts.source("faster-than-ollama").lines.filter { |line| line.starts_with?("| 600 |") }[0]
    speeds = row.replace(",", "").split("|").map { |cell| cell.trim }
    zeus = (600000 / speeds[2].to_f).round
    ollama = (600000 / speeds[3].to_f).round
    race = body.split("<figure class=\"race\"")[1].split("</figure>")[0]
    assert_contains(race, "<b>Zeus</b> <span>#{zeus} ms</span>")
    assert_contains(race, "<b>Ollama</b> <span>#{ollama} ms</span>")
    # 24 rows of 25 tokens in each lane, drawn twice, and where Zeus had finished
    assert_eq(race.scan("class=\"row").length, 48)
    assert_eq(race.scan("M[0-9.]+ 0h").length, 2400)
    assert_eq(race.scan("class=\"row late\"").length, 8)
    assert_eq(body.scan("js/race\\.js").length, 1)
  end

  test("shows the memory that the table of the post says") do
    body = res_body(get("/blog/no-garbage-collector"))
    rows = Posts.source("no-garbage-collector").lines.filter { |line| line.starts_with?("| Zeus") }
    held = rows.map { |row| row.split("|")[3].replace("MB", "").trim.to_f.round }
    figure = body.split("<figure class=\"race hold\"")[1].split("</figure>")[0]
    assert_contains(figure, "<b>Arena</b> <span>#{held[0]} MB</span>")
    assert_contains(figure, "<b>Without</b> <span>#{held[1]} MB</span>")
    # one row written again and again on one side, and twelve on the other
    assert_eq(figure.scan("class=\"row\"").length, 24)
    assert_eq(figure.scan("class=\"read\"").length, 13)
    assert_eq(body.scan("js/race\\.js").length, 1)
  end

  test("says the same of a call from Ruby in the chart and in the table") do
    source = Posts.source("slower-ruby")
    chart = res_body(get("/blog/slower-ruby")).split("<figure class=\"plot\"")[1].split("</figure>")[0]
    for name in ["Add floats", "Count how often each byte occurs"]
      row = source.lines.filter { |line| line.starts_with?("| #{name}") && line.includes?("times") }[0]
      assert_contains(chart, ">#{row.split("|")[4].trim}</text>")
    end
  end

  test("shows the ten broken compilers, and what the post says of them") do
    body = res_body(get("/blog/random-programs"))
    chart = body.split("<figure class=\"plot\"")[1].split("</figure>")[0]
    assert_eq(chart.scan(">(?:noticed|missed)</text>").length, 10)
    assert_contains(body.split("<figure class=\"needle\"")[1], "all 43,293 of them")
  end

  test("gives the game its seven columns, its program and its weights") do
    body = res_body(get("/blog/train-a-model"))
    assert_eq(body.scan("aria-label=\"Column [1-7]\"").length, 7)
    assert_eq(body.scan("js/duel\\.js").length, 1)
    for file in body.scan("data-(?:zeus|weights)=\"[^\"]+")
      assert_eq(res_status(get(file.split("\"")[1])), 200)
    end
    assert_eq(res_header(get("/js/zeus/duel.wasm"), "content-type"), "application/wasm")
    # 6,401 weights of four bytes
    assert_eq(File.size("public/js/zeus/duel.bin"), 25604)
    assert_not(res_body(get("/docs/memory")).includes?("js/duel.js"))
  end

  test("tells other sites what a post is about, with a picture that exists") do
    for post in Posts.list()
      body = res_body(get(Posts.path(post["slug"])))
      assert_contains(body, "<meta property=\"og:title\" content=\"#{html_escape(post["title"])}\">")
      assert_contains(body, "<meta property=\"og:image\" content=\"https://zeus.solisoft.net#{post["card"]}\">")
      assert_eq(body.scan("<meta name=\"description\"").length, 1)
      card = get(post["card"])
      assert_eq(res_status(card), 200)
      assert_eq(res_header(card, "content-type"), "image/png")
    end
    assert_not(res_body(get("/docs/memory")).includes?("og:title"))
  end

  test("has its posts in the search, section by section") do
    paths = JSON.parse(res_body(get("/search-index"))).map { |row| row[2] }
    for path in ["/blog", "/blog/train-a-model", "/blog/train-a-model#what-we-got-wrong"]
      assert(paths.includes?(path), path)
    end
  end

  test("answers 404, with the menu, for a post that does not exist") do
    for slug in ["nope", "..%2Foverview", "train-a-model.md"]
      response = get("/blog/#{slug}")
      assert_eq(res_status(response), 404)
      assert_contains(res_body(response), "There is no such page")
      assert_contains(res_body(response), "href=\"/blog\"")
    end
  end

  test("has one address for its list") do
    response = get("/docs/blog")
    assert_eq(res_status(response), 302)
    assert_eq(res_header(response, "location"), "/blog")
  end
end

describe("Markup") do
  test("shades the lines of an arena, and says where its memory goes") do
    page = Markup.render("```zeus\nfor i in 0..1\n  arena\n    x = 1 if i > 0\n  end\nend\n```\n")
    levels = page["html"].scan("line d\\d")
    assert_eq(levels, [
      "line d1",
      "line d2",
      "line d2",
      "line d2",
      "line d1"
    ])
    assert_eq(page["html"].scan("freed here").length, 1)
  end

  test("gives sections an address, and error codes a short one") do
    page = Markup.render("# T\n\n## Two `words`\n\n### E0301: gone\n")
    assert_eq(page["title"], "T")
    assert_eq(page["sections"], [{
      "id": "two-words",
      "title": "Two words"
    }])
    assert_contains(page["html"], "<h3 id=\"e0301\">")
  end

  # What a reader sees must be the source, whatever the colours.
  test("escapes code, and keeps its text whole") do
    samples = [
      ["zeus", "print(\"a < b # no\", 1) # <i> \"x\""],
      ["zeus", "names.push(\"line #" + "{n + 1}: #" + "{name}\") if x.length > LIMIT / 0xff"],
      ["c", "#include <stdio.h>"],
      ["c", "int32_t f(const double *xs, char **result); // note"],
      ["json", "\"start\": 47, \"safe\": true, \"help\": \"a # b\""],
      ["bash", "zeus build native/stats.zs --lib    # libstats.so"],
      ["help", "  zeus check FILE.zs [--json]      report errors"],
      ["error", "error[E0302]: `kept` <gone>"]
    ]
    for sample in samples
      html = Markup.paint(sample[0], sample[1])
      assert_eq(html.gsub("</?(span|a)[^>]*>", ""), html_escape(sample[1]))
    end
  end

  test("colours words by what they are") do
    html = Markup.paint("zeus", "export def total(xs: Float[]) -> Int  # sum")
    assert_eq(html.scan("class=\"\\w\">[^<]+").map(&{ |part|
      part.replace("class=\"", "").replace("\">", " ")
    }), ["k export", "k def", "f total", "t Float", "t Int", "c # sum"])
    assert_not(Markup.paint("help", "     header and a manifest").includes?("<span"))
    method = Markup.paint("zeus", "def next -> Int { @n + self.n }")
    assert_contains(method, "<span class=\"f\">next</span>")
    assert_contains(method, "@n + <span class=\"k\">self</span>.n")
    inside = Markup.paint("zeus", "\"n = #" + "{n + 1}\"")
    assert_contains(inside, "<span class=\"e\">#" + "{n + <span class=\"n\">1</span>}</span>")
    nested = Markup.paint("zeus", "\"a #" + "{\"b #" + "{n}\"}\" # c")
    assert_contains(
      nested,
      "{<span class=\"s\">&quot;b <span class=\"e\">#" + "{n}</span>&quot;</span>}</span>&quot;</span>"
    )
    assert_contains(nested, "<span class=\"c\"># c</span>")
  end
end
