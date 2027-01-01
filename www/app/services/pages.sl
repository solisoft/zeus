# The documentation: one Markdown file per page in `content/`, in this order.
# `tests/suite.rs` of the compiler checks every example in them.

const DOC_GROUPS = [
  {"name": "Discover", "pages": [
    ["overview", "Overview"],
    ["getting-started", "Getting started"],
    ["playground", "Playground"],
    ["tutorial", "Zeus in 15 minutes"],
    ["demos", "Demos"],
    ["benchmarks", "Benchmarks"]
  ]},
  {"name": "The language", "pages": [
    ["language", "Basics"],
    ["structs", "Structs and enums"],
    ["arrays", "Arrays and hashes"],
    ["texts", "Texts, files and JSON"],
    ["tests", "Errors and tests"],
    ["memory", "Memory"],
    ["cookbook", "Cookbook"]
  ]},
  {"name": "Go fast", "pages": [
    ["cores", "Several cores"],
    ["graphics-card", "The graphics card"],
    ["performance", "Performance"]
  ]},
  {"name": "Connect", "pages": [
    ["integrations", "Choose a host"],
    ["soli", "From Soli"],
    ["python", "From Python"],
    ["ruby", "From Ruby"],
    ["browser", "From JavaScript"],
    ["c", "From C"]
  ]},
  {"name": "Models", "pages": [["model", "Use a model"], ["train", "Train your own"]]},
  {"name": "Look up", "pages": [
    ["api", "Standard library"],
    ["specification", "Specification"],
    ["command-line", "Command line"],
    ["editors", "Editors"],
    ["errors", "Compiler errors"]
  ]},
  {"name": "Project", "pages": [
    ["blog", "Blog"],
    ["internals", "Inside the compiler"],
    ["changelog", "Changelog"]
  ]}
]

# Pages that became a part of another one.
const OLD_PAGES = {"island": "/docs/demos#an-island-and-its-rain", "workshop": "/docs/soli#examples-to-change"}

# Sections that went from a page to others. The server never sees the part of an
# address after `#`, so `js/moved.js` follows them.
const MOVED = {"language": {
  "structs": ["structs", "methods", "enums", "functions-for-any-type", "structs-and-enums-for-any-type"],
  "arrays": ["arrays", "blocks", "in-your-own-functions", "hashes"],
  "texts": ["strings", "cutting-and-searching", "new-texts", "numbers-in-a-text", "files-input-and-arguments", "json"],
  "tests": ["values-that-can-be-absent", "errors", "tests"],
  "memory": ["what-a-library-keeps"],
  "cores": ["several-cores", "rows", "totals", "vectors"],
  "graphics-card": ["the-graphics-card"],
  "c": ["calling-c"]
}, "model": {"train": [
  "what-each-file-does",
  "what-makes-it-fast",
  "compared-with-c",
  "training-your-own",
  "on-several-machines"
]}}

# The Greeks called on Zeus by another name for each thing they asked of him, and
# each page has the one that suits it: [as carved, in our letters, what it says].
# Inscriptions have capitals and no accents. The last one is for a lost reader.
const DIVINE_NAMES = {
  "api": ["ΑΓΟΡΑΙΟΣ", "Agoraios", "who guards the marketplace"],
  "tutorial": ["ΠΑΙΔΟΤΡΟΦΟΣ", "Paidotrophos", "who nurtures the young"],
  "playground": ["ΟΛΥΜΠΙΟΣ", "Olympios", "of Olympus"],
  "cookbook": ["ΜΗΤΙΕΤΑ", "Metieta", "wise in counsel"],
  "integrations": ["ΟΜΑΓΥΡΙΟΣ", "Homagyrios", "who brings people together"],
  "getting-started": [
    "ΟΥΡΙΟΣ",
    "Ourios",
    "who sends a fair wind"
  ],
  "language": ["ΟΡΚΙΟΣ", "Horkios", "who holds you to your oath"],
  "structs": ["ΦΡΑΤΡΙΟΣ", "Phratrios", "who keeps the clans together"],
  "arrays": ["ΚΤΗΣΙΟΣ", "Ktesios", "who guards the storeroom"],
  "texts": ["ΠΑΝΟΜΦΑΙΟΣ", "Panomphaios", "from whom every voice comes"],
  "tests": ["ΣΩΤΗΡ", "Soter", "the saviour"],
  "cores": ["ΕΚΑΤΟΜΒΑΙΟΣ", "Hekatombaios", "who takes a hundred oxen at once"],
  "graphics-card": ["ΑΣΤΕΡΟΠΗΤΗΣ", "Asteropetes", "who hurls the lightning"],
  "train": ["ΓΕΩΡΓΟΣ", "Georgos", "the farmer, who makes things grow"],
  "memory": ["ΕΡΚΕΙΟΣ", "Herkeios", "who guards the walled courtyard"],
  "demos": ["ΣΗΜΑΛΕΟΣ", "Semaleos", "who gives signs"],
  "model": ["ΜΟΙΡΑΓΕΤΗΣ", "Moiragetes", "who leads the Fates, and knows what comes next"],
  "soli": ["ΟΜΟΓΝΙΟΣ", "Homognios", "who watches over kin"],
  "python": ["ΞΕΝΙΟΣ", "Xenios", "who protects the guest"],
  "ruby": ["ΦΙΛΙΟΣ", "Philios", "who guards friendship"],
  "browser": ["ΠΑΝΕΛΛΗΝΙΟΣ", "Panhellenios", "of all the Greeks, wherever they are"],
  "c": ["ΠΑΤΡΩΙΟΣ", "Patroos", "of the ancestors"],
  "specification": ["ΠΙΣΤΙΟΣ", "Pistios", "who keeps his word"],
  "command-line": ["ΒΑΣΙΛΕΥΣ", "Basileus", "the king, who commands"],
  "editors": ["ΕΠΟΨΙΟΣ", "Epopsios", "who watches from above"],
  "errors": ["ΝΑΙΟΣ", "Naios", "who answers at Dodona"],
  "performance": ["ΚΕΡΑΥΝΙΟΣ", "Keraunios", "of the thunderbolt"],
  "benchmarks": ["ΑΓΩΝΙΟΣ", "Agonios", "who presides over contests"],
  "internals": ["ΚΑΤΑΙΒΑΤΗΣ", "Kataibates", "who comes down in the lightning"],
  "blog": ["ΒΟΥΛΑΙΟΣ", "Boulaios", "who sits with the council"],
  "changelog": ["ΤΕΛΕΙΟΣ", "Teleios", "who brings things to completion"],
  "": ["ΝΕΦΕΛΗΓΕΡΕΤΑ", "Nephelegereta", "who gathers the clouds"]
}

class Pages
  static def groups
    DOC_GROUPS
  end

  static def list
    DOC_GROUPS.map { |group| group["pages"] }.flatten(1)
  end

  static def path(slug)
    return "/" if slug == "overview"
    return "/blog" if slug == "blog"

    "/docs/#{slug}"
  end

  static def moved(slug)
    MOVED[slug]
  end

  # Where a page that is gone went, or nil.
  static def old(slug)
    OLD_PAGES[slug]
  end

  static def divine_name(slug)
    DIVINE_NAMES[slug]
  end

  static def source(slug)
    source = slurp("content/#{slug}.md")
    slug == "api" ? source + "\n" + Reference.source() : source
  end

  # Send one record per heading. A query stays in the browser. Skip code
  # fences when looking for headings, but include their contents in searches.
  static def search_index
    rows = []
    for page in Pages.list()
      rows = rows + Pages.search_rows(page[1], Pages.path(page[0]), Pages.source(page[0]))
    end
    for post in Posts.list()
      rows = rows + Pages.search_rows(post["title"], Posts.path(post["slug"]), Posts.source(post["slug"]))
    end
    rows
  end

  static def search_rows(name, path, source)
    rows = []
    title = name
    url = path
    words = []
    for part in Markup.parts(source)
      for line in part["lines"]
        if part["fence"].nil? && (line.starts_with?("## ") || line.starts_with?("### "))
          rows.push([name, title, url, words.join(" ")])
          heading = line.substring(line.starts_with?("### ") ? 4 : 3)
          title = heading.replace("`", "")
          url = "#{path}##{Markup.anchor(heading)}"
          words = []
        else
          words.push(line)
        end
      end
    end
    rows.push([name, title, url, words.join(" ")])
    rows
  end

  # A page ready to show, or nil: the slug comes from the address, so only the
  # names of the list reach the file system.
  static def open(slug)
    pages = Pages.list()
    at = pages.index_of(pages.find(&{ |page|
      page[0] == slug
    }))
    return nil if at.nil? || at < 0

    page = Markup.render(Pages.source(slug))
    page["slug"] = slug
    page["previous"] = at > 0 ? pages[at - 1] : nil
    page["next"] = at + 1 < pages.length ? pages[at + 1] : nil
    page
  end
end
