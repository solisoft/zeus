# What `JSON.stringify` writes, which is the same text in both languages.
print(JSON.stringify(3), JSON.stringify(-9223372036854775807), JSON.stringify(true), JSON.stringify("a"))
print(JSON.stringify([1, 2, 3]), JSON.stringify(["a", ""]), JSON.stringify([[1], [2, 3]]))
print(JSON.stringify({"a": 1, "b": 2}), JSON.stringify({"x": [1.5]}), JSON.stringify({1: "one"}))

# Floats always have a point or an exponent.
print(JSON.stringify([1.0, 2.5, -0.0, 0.1, 100.0, 1234567.891]))
print(["1e15", "1e16", "1.5e16", "123456789012345678", "1e-5", "0.000012345", "1e-6", "1e-7"].map { |s| JSON.stringify(float(s)) })

# Texts.
print(JSON.stringify("a \"quote\", a \\, a /, a\nline and a\ttab"))
print(JSON.stringify("é 🎉 <&>"))
