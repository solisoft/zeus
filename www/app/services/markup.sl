# Markdown to HTML, with what a language reference needs on top: an address for
# each section, coloured code, and the arenas of a Zeus program made visible.

# A text can hold others, up to three between `#{` and `}`. Without groups: Soli
# limits how deep they go in an expression.
const HELD = "\"[^\"]*\"[^{}\"]*"
const INSERTED = ["", HELD, HELD + HELD, HELD + HELD + HELD].map { |held| "#\\{[^{}\"]*" + held + "\\}" }.join("|")
const TEXT = "\"(?:\\\\.|" + INSERTED + "|[^\"\\\\])*\""
const TEXT_PARTS = "\\\\.|" + INSERTED + "|[^#\\\\]+|."
const COMMENT_OR_TEXT = "(?:#|//)[^\\n]*|" + TEXT
const NUMBER = "0[xb][0-9a-fA-F_]+|\\d[\\d_]*(?:\\.\\d+)?(?:e[-+]?\\d+)?"
const CODE_TOKENS = COMMENT_OR_TEXT + "|" + NUMBER + "|@?[A-Za-z_][A-Za-z0-9_]*|\\s+|."
const RUBY_WORDS = [
  "and",
  "arena",
  "begin",
  "break",
  "case",
  "const",
  "def",
  "do",
  "else",
  "elsif",
  "end",
  "enum",
  "export",
  "extern",
  "false",
  "for",
  "gpu",
  "if",
  "in",
  "keep",
  "let",
  "match",
  "next",
  "not",
  "or",
  "parallel",
  "pure",
  "return",
  "self",
  "struct",
  "then",
  "true",
  "unless",
  "when",
  "while",
  "try",
  "catch",
  "finally",
  "rescue",
  "throw",
  "nil",
  "null"
]
const C_WORDS = ["const", "for", "if", "return", "struct", "typedef", "union"]
const PYTHON_WORDS = [
  "as",
  "except",
  "for",
  "from",
  "import",
  "in",
  "try"
]
const JAVASCRIPT_WORDS = [
  "catch",
  "const",
  "from",
  "if",
  "import",
  "instanceof",
  "new",
  "throw",
  "try"
]
const C_TYPES = ["char", "double", "int", "void"]
# The lines of Zeus that have their own `end`, by their first word or by a later
# one: `x = match n`, `=> begin`, `xs.each do |x|`.
const BLOCK_START = "^(arena|case|def|enum|export|pure (def|export)|for|gpu|if|match|parallel|struct|unless|while)\\b"
const BLOCK_INSIDE = "([=(,] |\\(|=> |return )(match|case|if)\\b|=> begin$|\\bdo( \\|[^|]*\\|)?$"

class Markup
  # {title, html, blocks, sections}: `blocks` are the pieces of `html`, for a page
  # that lays them out itself, and `sections` the `##` headings, for the menu.
  static def render(source)
    page = {
      "title": "",
      "html": [],
      "blocks": [],
      "sections": []
    }
    for part in Markup.parts(source)
      if part["fence"].nil?
        Markup.add_prose(page, part["lines"])
      else
        page["html"].push(Markup.block(part["fence"], part["lines"]))
      end
    end
    page["blocks"] = page["html"].reject { |block| block.blank? }
    page["html"] = page["html"].join("\n")
    page
  end

  # The source cut at its code fences: `fence` is what follows the backquotes,
  # and nil for the text between two blocks.
  static def parts(source)
    parts = [{"fence": nil, "lines": []}]
    for line in source.lines
      if line.starts_with?("```")
        fence = parts.last["fence"].nil? ? line.substring(3) : nil
        parts.push({"fence": fence, "lines": []})
      else
        parts.last["lines"].push(line)
      end
    end
    parts
  end

  static def add_prose(page, lines)
    text = []
    for line in lines
      if line.starts_with?("# ")
        page["title"] = line.substring(2)
      elsif line.starts_with?("## ") || line.starts_with?("### ")
        page["html"].push(Markup.prose(text))
        text = []
        page["html"].push(Markup.heading(page, line))
      else
        text.push(line)
      end
    end
    page["html"].push(Markup.prose(text))
  end

  static def heading(page, line)
    level = line.starts_with?("### ") ? 3 : 2
    text = line.substring(level + 1)
    id = Markup.anchor(text)
    if level == 2
      page["sections"].push({"id": id, "title": text.replace("`", "")})
    end
    inner = Markdown.to_html(text).trim.replace("<p>", "").replace("</p>", "")
    "<h#{level} id=\"#{id}\"><a href=\"##{id}\">#{inner}</a></h#{level}>"
  end

  static def prose(lines)
    text = lines.join("\n")
    return "" if text.blank?

    html = Markdown.to_html(text)
    html.replace("<table>", "<div class=\"table\" tabindex=\"0\"><table>").replace("</table>", "</table></div>")
  end

  # An error code is its own address: /docs/errors#e0301.
  static def anchor(text)
    return "json-methods" if text == "`JSON`"
    return text.substring(0, 5).downcase if Regex.matches("^E\\d{4}", text)

    text.slugify
  end

  # A line of Zeus is shaded by the number of arenas open there, and the `end`
  # of each one says that its memory goes.
  static def block(fence, lines)
    lang = fence.split(" ")[0]
    lang = "text" if lang.blank?
    depth = 1
    open = []
    rows = []
    for line in lines
      word = lang == "zeus" ? line.trim.split(" ")[0].to_s : ""
      open.push(word) if lang == "zeus" && Markup.opens?(line.split(" #")[0].trim)
      depth += 1 if word == "arena"
      level = depth
      freed = word == "end" && open.pop == "arena"
      depth -= 1 if freed
      note = freed ? "<i class=\"freed\">freed here</i>" : ""
      rows.push("<span class=\"line d#{level}\">#{Markup.paint(lang, line)}#{note}\n</span>")
    end
    title = {"output": "Output", "error": "Error"}[lang]
    caption = title.nil? ? "" : "<figcaption>#{title}</figcaption>"
    "<figure class=\"code #{lang}\">#{caption}<pre tabindex=\"0\"><code>#{rows.join("")}</code></pre></figure>"
  end

  static def opens?(line)
    Regex.matches(BLOCK_START, line) || Regex.matches(BLOCK_INSIDE, line)
  end

  static def paint(lang, line)
    safe = html_escape(line)
    if lang == "error"
      code = "<span class=\"bad\">error[<a href=\"/docs/errors#e$2\">$1</a>]</span>"
      return safe.gsub("^error\\[(E(\\d{4}))\\]", code).gsub("(\\^+)$", "<span class=\"bad\">$1</span>")
    end

    return Markup.paint_shell(safe, "[\\w./]+") if lang == "bash"
    return Markup.paint_shell(safe, "zeus") if lang == "help"
    unless ["zeus", "soli", "ruby", "context", "c", "python", "javascript", "json"].includes?(lang)
      return safe
    end

    # `#` opens a comment everywhere but in C.
    if lang == "c" && line.starts_with?("#")
      return safe.gsub("^(#\\w+)( .*)$", "<span class=\"k\">$1</span><span class=\"s\">$2</span>")
    end

    words = {
      "c": C_WORDS,
      "python": PYTHON_WORDS,
      "javascript": JAVASCRIPT_WORDS
    }[lang] ?? RUBY_WORDS
    Markup.paint_code(line, words, lang == "json")
  end

  # The command, its options and the comment at the end. In the text of
  # `zeus --help`, only `zeus` starts a command.
  static def paint_shell(safe, command)
    painted = safe.gsub("(^|[\\s\\[])(--?[A-Za-z][\\w-]*)", "$1<span class=\"t\">$2</span>")
    painted = painted.gsub("^(\\s*)(#{command})( |$)", "$1<span class=\"f\">$2</span>$3")
    painted.gsub("(^|\\s)(# .*)$", "$1<span class=\"c\">$2</span>")
  end

  static def paint_code(line, words, json)
    tokens = Regex.find_all(CODE_TOKENS, line).map { |token| token["match"] }
    html = []
    before = ""
    for text, i in tokens
      after = i + 1 < tokens.length ? tokens[i + 1] : ""
      kind = Markup.kind(text, before, after, words)
      kind = "t" if json && kind == "s" && after == ":"
      inner = kind == "s" ? Markup.interpolated(text, words) : html_escape(text)
      html.push(kind.blank? ? inner : "<span class=\"#{kind}\">#{inner}</span>")
      before = text unless text.blank?
    end
    html.join("")
  end

  # k: keyword, t: type, s: text, n: number or constant, f: function, c: comment.
  static def kind(text, before, after, words)
    return "s" if text.starts_with?("\"")
    return "c" if text.starts_with?("#") || text.starts_with?("//")
    return "n" if Regex.matches("^(\\d|[A-Z][A-Z0-9_]+$)", text)
    return "" unless Regex.matches("^@?[A-Za-z_]", text)
    return "k" if words.includes?(text) && before != "." && before != "def"
    return "t" if Regex.matches("^[A-Z]|_t$", text) || C_TYPES.includes?(text)
    return "f" if after == "(" || before == "def"

    ""
  end

  # The code between `#{` and `}` is code again.
  static def interpolated(text, words)
    parts = Regex.find_all(TEXT_PARTS, text).map do |part|
      piece = part["match"]
      if piece.starts_with?("#" + "{")
        code = Markup.paint_code(piece.substring(2, piece.length - 1), words, false)
        "<span class=\"e\">#" + "{" + code + "}</span>"
      else
        html_escape(piece)
      end
    end
    parts.join("")
  end
end
