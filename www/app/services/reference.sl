# The compiler tests the signatures in the specification. Reuse those rows
# here so the searchable reference and the language rules cannot drift apart.
const RECEIVERS = {
  "Functions": "",
  "The types": "Type",
  "Any value": "Value",
  "What can be absent": "Optional",
  "Arrays": "Array",
  "Hashes": "Hash",
  "Texts": "String",
  "Every number": "Number",
  "Integers": "Int",
  "Numbers with a point": "Float",
  "Every type of number": "Number",
  "Vectors": "Vector",
  "Structs": "Struct",
  "Enums": "Enum",
  "Math": "Math",
  "File": "File",
  "System": "System",
  "JSON": "JSON",
  "The variants": "Json"
}

class Reference
  static def source
    tables = slurp("content/specification.md").split("## Names that come with the language").last
    entries = []
    for group in tables.split("### ").drop(1)
      lines = group.lines
      heading = lines.first.replace("`", "")
      key = RECEIVERS.keys.find { |prefix| heading.starts_with?(prefix) }
      receiver = RECEIVERS[key]
      entries.push("## #{heading}")
      for line in lines
        next unless line.starts_with?("| `")

        parts = line.split("` | ")
        signature = parts.first.substring(3).replace("\\|", "|")
        name = signature.scan("^[A-Za-z0-9_?]+").first
        title = receiver.blank? ? name : "#{receiver}.#{name}"
        description = parts.drop(1).join("` | ").trim
        entries.push("### #{title}")
        entries.push("`#{signature}`")
        entries.push(description.substring(0, description.length - 1).trim)
      end
    end
    entries.join("\n\n")
  end
end
