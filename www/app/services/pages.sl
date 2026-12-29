# The documentation: one Markdown file per page in `content/`, in this order.
# `tests/suite.rs` of the compiler checks every example in them.

const DOC_GROUPS = [
  {"name": "Learn", "pages": [
    ["overview", "Overview"],
    ["getting-started", "Getting started"],
    ["language", "Language"],
    ["memory", "Memory"]
  ]},
  {"name": "Connect", "pages": [
    ["soli", "From Soli"],
    ["python", "From Python"],
    ["c", "From C"]
  ]},
  {"name": "Look up", "pages": [
    ["command-line", "Command line"],
    ["errors", "Errors"],
    ["performance", "Performance"],
    ["internals", "Inside the compiler"],
    ["changelog", "Changelog"]
  ]}
]

class Pages
  static def groups
    DOC_GROUPS
  end

  static def list
    DOC_GROUPS.map { |group| group["pages"] }.flatten(1)
  end

  static def path(slug)
    slug == "overview" ? "/" : "/docs/#{slug}"
  end

  # A page ready to show, or nil: the slug comes from the address, so only the
  # names of the list reach the file system.
  static def open(slug)
    pages = Pages.list()
    at = pages.index_of(pages.find(&{ |page|
      page[0] == slug
    }))
    return nil if at.nil? || at < 0

    page = Markup.render(slurp("content/#{slug}.md"))
    page["slug"] = slug
    page["previous"] = at > 0 ? pages[at - 1] : nil
    page["next"] = at + 1 < pages.length ? pages[at + 1] : nil
    page
  end
end
