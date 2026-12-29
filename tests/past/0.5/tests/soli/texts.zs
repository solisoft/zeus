# The functions of the texts, with what is at their edges.
def show(parts: String[])
  print("#{parts.length}: " + parts.join("|"))
end

# Parts.
show("a,b,,c,".split(","))
show("a--b-c--".split("--"))
show("".split(","))
show(" a  b ".split)
show("aé😀".split(""))
show("one two".split("nothing"))
show("a\nb\r\n\nc\n".lines)
show("no end".lines)
show("".lines)
show("aé😀".chars)
show("a long line, with many parts, some of them long enough to matter, and others not".split(", "))
print("aécdef".substring(1, 3), "aécdef".substring(4, 99), "aécdef".substring(2), "aécdef".substring(-2))
print("[" + "abc".substring(2, 1) + "]", "[" + "abc".substring(9) + "]")
print("[" + "  a b\t\n".trim + "]", "[" + "  a ".lstrip + "]", "[" + "  a ".rstrip + "]", "[" + " \n".strip + "]")
print("config.json".delete_suffix(".json"), "config.json".delete_prefix("con"), "config".delete_suffix(".json"))

# Searching.
print("aéb".index_of("b"), "abc".index_of("z"), "abc".index_of(""), "aab".index_of("ab"))
print("a text with its needle near the end".index_of("needle"))
print("abc".starts_with?("ab"), "abc".starts_with?("b"), "abc".ends_with?("bc"), "bc".ends_with?("abc"))
print("abc".includes?("bc"), "abc".includes?("d"), "abc".contains?(""), "".includes?("a"))
print("abab".count("ab"), "aaa".count("aa"), "abc".count(""), "a,b,c".count(","))
print("".empty?, " ".empty?)

# New texts.
print("abc".replace("", "."), "aXbX".replace("X", "--"), "aa".replace("a", "aa"), "abc".replace("b", ""))
print("straße".upcase, "ÉA Ω".downcase, "éa BC".capitalize, "ﬁn".upcase, "İ".downcase.length)
print("ΟΔΟΣ ΑΣ. Σ".downcase, "ΑΣΑ".downcase)
print("42".lpad(5, "0"), "[" + "42".rpad(5) + "]", "é".lpad(3, "ab"), "long".lpad(2), "[" + "a".lpad(3, "") + "]")
print("ab" * 3, "[" + "ab" * 0 + "]", "-" * 20)
print("abc".reverse, "aé😀".reverse)
print("é".ord, "a".ord, 233.chr, 128512.chr)

# Numbers. `to_i` and `to_f` give 0 when there is none.
print("12".to_i, " 12 ".to_i, "-5".to_i, "+5".to_i, "3.9".to_i, "1e3".to_i, "12abc".to_i, "".to_i, "inf".to_i)
print("99999999999999999999".to_i, "-99999999999999999999".to_i)
print("1.5e3".to_f, ".5".to_f, "5.".to_f, "1,5".to_f, " 2.5 ".to_f, "-0".to_f, "nan".to_f, "inf".to_f, "x".to_f)
print("0.1".to_f + "0.2".to_f, "1e400".to_f, "123456789012345678901234567890".to_f)
print("ff".to_i(16), "0xff".to_i(16), "-101".to_i(2), "zz".to_i(36), "9".to_i(8), 255.to_s(16), 5.to_s(2))
print(int("12"), int("+3"), int("-0"), int(3.9), float("1.5"), float("-.5e-3"), float(2))
for text in ["12a", " 12 ", "", "1.5", "9223372036854775808"]
  print(int(text)) rescue print("no int: " + text)
end
for text in ["z", " 1.5 ", "", "1_0", "0x10", "1e"]
  print(float(text)) rescue print("no float: " + text)
end
print(3.14159.round(2), 1.005.round(2), 1234.5.round(-2), 2.5.round, 0.1.round(5))
print(5.clamp(1, 3), 0.clamp(1, 3), 2.clamp(1, 3), 5.clamp(3, 1), 1.5.clamp(2.0, 3.0))

# Characters.
for c in "aé😀b"
  next if c == "é"

  print(c, c.bytesize)
end
vowels = 0
for c in "a text goes by its characters"
  vowels += 1 if "aeiou".includes?(c)
end
print(vowels)
for c in ""
  print("never")
end
