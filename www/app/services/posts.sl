# The posts of the blog, newest first: one Markdown file each in `content/blog/`.
# `tests/suite.rs` of the compiler checks their examples, as it does for the pages.
# `picture` is the view that the list shows beside each one. `card` is the
# picture that other sites show next to a link, of 1200 by 630.
const POSTS = [
  {
    "slug": "slower-ruby",
    "date": "January 2, 2027",
    "summary":
      "Ruby adds 131,072 floats in 1.2 ms. Our function took 0.01, and the call to it 2.2. Where the time went, how "
      + "the same call came down to 0.34 ms, and how to know beforehand if native code can help you.",
    "picture": "crossing",
    "card": "/images/blog/slower-ruby.png"
  },
  {
    "slug": "random-programs",
    "date": "January 2, 2027",
    "summary":
      "Every night, tens of thousands of programs that nobody has written go through the compiler. What they found in "
      + "three nights, and what happened to ten compilers that we broke on purpose: nothing noticed four of them.",
    "picture": "needle",
    "card": "/images/blog/random-programs.png"
  },
  {
    "slug": "no-garbage-collector",
    "date": "January 1, 2027",
    "summary":
      "One word gives the memory of a loop back at each turn: 2 MB in place of 506. How the compiler makes sure that "
      + "nothing uses it afterwards, without a sign in the types, and the right programs that it refuses.",
    "picture": "arena",
    "card": "/images/blog/no-garbage-collector.png"
  },
  {
    "slug": "faster-than-ollama",
    "date": "January 1, 2027",
    "summary":
      "A language model in 1,869 lines of Zeus reads a text of 600 tokens in 117 ms, and Ollama in 174, on the same "
      + "graphics card. How it got there in one day, and where Ollama stays ahead.",
    "picture": "race",
    "card": "/images/blog/faster-than-ollama.png"
  },
  {
    "slug": "train-a-model",
    "date": "January 1, 2027",
    "summary": "A small network learns Connect Four by playing against itself, in seven seconds and 399 lines of Zeus. "
    + "Then the same for chess and card games, and the mistakes that cost us the most time.",
    "picture": "four",
    "card": "/images/blog/train-a-model.png"
  }
]

# The charts of the posts, and the game. `<!-- figure learning -->` in a post puts one there.
const FIGURES = ["learning", "by-heart", "duel", "race", "day", "arena", "crossing", "broken", "needle"]

class Posts
  static def list
    POSTS.map { |post| post.merge({"title": Posts.title(post["slug"])}) }
  end

  static def figures
    FIGURES
  end

  # What a post writes where it wants the chart.
  static def mark(name)
    "<!-- figure #{name} -->"
  end

  static def path(slug)
    "/blog/#{slug}"
  end

  static def source(slug)
    slurp("content/blog/#{slug}.md")
  end

  static def title(slug)
    Posts.source(slug).lines[0].substring(2)
  end

  # A post ready to show, or nil: only the slugs of the list reach the file system.
  # Its page is the one of the blog in the menu, with the sections of the post.
  static def open(slug)
    post = POSTS.find { |entry| entry["slug"] == slug }
    return nil if post.nil?

    page = Markup.render(Posts.source(slug))
    page["slug"] = "blog"
    page.merge({"post": post})
  end
end
