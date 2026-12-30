# The documentation: one Markdown file per page in `content/`, in this order.
# `tests/suite.rs` of the compiler checks every example in them.

const DOC_GROUPS = [
  {"name": "Learn", "pages": [
    ["overview", "Overview"],
    ["getting-started", "Getting started"],
    ["language", "Language"],
    ["memory", "Memory"],
    ["demos", "Demos"],
    ["island", "An island and its rain"],
    ["workshop", "Soli workshop"],
    ["model", "A language model"]
  ]},
  {"name": "Connect", "pages": [
    ["soli", "From Soli"],
    ["python", "From Python"],
    ["browser", "From JavaScript"],
    ["c", "From C"]
  ]},
  {"name": "Look up", "pages": [
    ["specification", "Specification"],
    ["command-line", "Command line"],
    ["editors", "Editors"],
    ["errors", "Errors"],
    ["performance", "Performance"],
    ["internals", "Inside the compiler"],
    ["changelog", "Changelog"]
  ]}
]

# The Greeks called on Zeus by another name for each thing they asked of him, and
# each page has the one that suits it: [as carved, in our letters, what it says].
# Inscriptions have capitals and no accents. The last one is for a lost reader.
const DIVINE_NAMES = {
  "getting-started": [
    "ΟΥΡΙΟΣ",
    "Ourios",
    "who sends a fair wind"
  ],
  "language": ["ΟΡΚΙΟΣ", "Horkios", "who holds you to your oath"],
  "memory": ["ΕΡΚΕΙΟΣ", "Herkeios", "who guards the walled courtyard"],
  "demos": ["ΣΗΜΑΛΕΟΣ", "Semaleos", "who gives signs"],
  "island": ["ΥΕΤΙΟΣ", "Hyetios", "who sends the rain"],
  "workshop": ["ΜΗΤΙΕΤΑ", "Metieta", "of wise counsel"],
  "model": ["ΜΟΙΡΑΓΕΤΗΣ", "Moiragetes", "who leads the Fates, and knows what comes next"],
  "soli": ["ΟΜΟΓΝΙΟΣ", "Homognios", "who watches over kin"],
  "python": ["ΞΕΝΙΟΣ", "Xenios", "who protects the guest"],
  "browser": ["ΠΑΝΕΛΛΗΝΙΟΣ", "Panhellenios", "of all the Greeks, wherever they are"],
  "c": ["ΠΑΤΡΩΙΟΣ", "Patroos", "of the ancestors"],
  "specification": ["ΠΙΣΤΙΟΣ", "Pistios", "who keeps his word"],
  "command-line": ["ΒΑΣΙΛΕΥΣ", "Basileus", "the king, who commands"],
  "editors": ["ΕΠΟΨΙΟΣ", "Epopsios", "who watches from above"],
  "errors": ["ΝΑΙΟΣ", "Naios", "who answers at Dodona"],
  "performance": ["ΚΕΡΑΥΝΙΟΣ", "Keraunios", "of the thunderbolt"],
  "internals": ["ΚΑΤΑΙΒΑΤΗΣ", "Kataibates", "who comes down in the lightning"],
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
    slug == "overview" ? "/" : "/docs/#{slug}"
  end

  static def divine_name(slug)
    DIVINE_NAMES[slug]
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
