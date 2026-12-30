# A fixed set of small inputs, shared by the native and WebAssembly calls.
const SALES = [
  [0, "Paper, ivory", 5, 1200],
  [1, "Ink", 12, 850],
  [2, "Blue\ncloth", 4, 2400],
  [0, "Pen", 10, 300],
  [1, "", 3, 1500],
  [2, "Brush", 2, 3500]
]

class Workshop
  static def number(value, fallback, low, high)
    return fallback if value.nil? || value.to_s.scan("^[0-9]{1,6}$").length == 0

    n = value.to_i
    n < low ? low : (n > high ? high : n)
  end

  static def log
    lines = []
    for i in 0 ... 1000
      status = i % 17 == 0 ? 503 : 200
      route = i % 3 + 1
      lines.push("#{i % 24} #{route} #{status} #{10 + (i * 43 % 211) * route}\n")
    end
    lines.join("") * 10
  end

  static def traffic(log, route, hours)
    times = []
    errors = 0
    for line in log.lines
      fields = line.split(" ")
      next if fields[0].to_i >= hours
      next if route != 0 && fields[1].to_i != route
      errors += 1 if fields[2].to_i >= 400
      times.push(fields[3].to_i)
    end
    n = times.length
    if n == 0
      return [0, 0, 0, 0, 0]
    end

    sorted = times.sort
    [n, errors, sorted[(n - 1) / 2], sorted[(95 * n - 1) / 100], sorted[(99 * n - 1) / 100]]
  end

  # The opening and section headings are the searchable text of each page.
  static def documents
    Pages.list().map do |page|
      source = slurp("content/#{page[0]}.md")
      headings = source.scan("(?m)^[#]{1,3} [^\n]+")
      headings.push(source.substring(0, 800))
      headings.join(" ").downcase.scan("[a-z0-9]+")
    end
  end

  static def inputs(kind, q)
    if kind == "traffic"
      return [Workshop.log(), Workshop.number(q["route"], 0, 0, 3), Workshop.number(q["hours"], 24, 1, 24)]
    end

    if kind == "sales"
      csv = SALES.map { |r| "#{r[0]},\"#{r[1]}\",#{r[2]},#{r[3]}\n" }.join("")
      return [csv, Workshop.number(q["column"], 1, 0, 1)]
    end
    rows = SALES.map { |r| [r[3], r[2]] }.flatten(1)
    if kind == "sheet"
      return [
        rows,
        Workshop.number(q["price"], 1200, 0, 99999),
        Workshop.number(q["units"], 5, 1, 999),
        Workshop.number(q["percent"], 10, 0, 100)
      ]
    end

    if kind == "discounts"
      return [rows, Workshop.number(q["minimum"], 9000, 0, 99999), Workshop.number(q["bulk"], 10, 1, 999)]
    end

    if kind == "flight"
      return [
        Workshop.number(q["gravity"], 420, 50, 900),
        Workshop.number(q["drag"], 10, 0, 100),
        Workshop.number(q["steps"], 240, 0, 480)
      ]
    end

    if kind == "search"
      query = (q["term"] || "memory").to_s.substring(0, 64).downcase.scan("[a-z0-9]+").uniq.join(" ")
      return [Workshop.documents().map { |words| words.join(" ") }.join("\n"), query]
    end
    if kind == "similar"
      terms = [
        "memory",
        "array",
        "arrays",
        "type",
        "types",
        "file",
        "function",
        "functions",
        "text",
        "model",
        "language",
        "program",
        "numbers",
        "library",
        "soli",
        "zeus",
        "errors",
        "strings",
        "card",
        "cores"
      ]
      documents = Workshop.documents()
      matrix = documents.map { |words| terms.map { |term| words.count(term) } }.flatten(1)
      return [matrix, terms.length, Workshop.number(q["page"], 3, 0, documents.length - 1)]
    end
    nil
  end

  static def compute(lib, kind, a)
    return lib.traffic(a[0], a[1], a[2]) if kind == "traffic"
    return lib.sales(a[0], a[1]) if kind == "sales"
    return lib.sheet(a[0], a[1], a[2], a[3]) if kind == "sheet"
    return lib.discounts(a[0], a[1], a[2]) if kind == "discounts"
    return lib.search(a[0], a[1]) if kind == "search"
    return lib.similar(a[0], a[1], a[2]) if kind == "similar"

    lib.flight(a[0], a[1], a[2])
  end
end
