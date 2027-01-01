# The posts of the blog, newest first: one Markdown file each in `content/blog/`.
# `tests/suite.rs` of the compiler checks their examples, as it does for the pages.
# `picture` is the view that the list shows beside the newest one. `card` is the
# picture that other sites show next to a link, of 1200 by 630.
const POSTS = [{
  "slug": "train-a-model",
  "date": "January 1, 2027",
  "summary": "A small network learns Connect Four by playing against itself, in seven seconds and 399 lines of Zeus. "
  + "Then the same for chess and card games, and the mistakes that cost us the most time.",
  "picture": "four",
  "card": "/images/blog/train-a-model.png"
}]

# The charts of the posts, and the game. `<!-- figure learning -->` in a post puts one there.
const FIGURES = ["learning", "by-heart", "duel"]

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
