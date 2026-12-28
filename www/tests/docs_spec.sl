describe("the documentation") do
  test("shows every page of the menu") do
    for page in Pages.list()
      response = get(Pages.path(page[0]))
      assert_eq(res_status(response), 200)
      assert_contains(res_body(response), "aria-current=\"page\">#{html_escape(page[1])}</a>")
    end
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

  test("gives the overview one address") do
    response = get("/docs/overview")
    assert_eq(res_status(response), 302)
    assert_eq(res_header(response, "location"), "/")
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
    inside = Markup.paint("zeus", "\"n = #" + "{n + 1}\"")
    assert_contains(inside, "<span class=\"e\">#" + "{n + <span class=\"n\">1</span>}</span>")
  end
end
