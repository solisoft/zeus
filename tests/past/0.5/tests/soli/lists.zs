# The functions of the arrays that take no block.
xs = [3, 1, 4, 1, 5]
print(xs.includes?(4), xs.includes?(9), xs.index_of(1), xs.index_of(9), xs.count(1), xs.count { |x| x > 2 })
print([1.5, 2.0].includes?(2.0), ["a", "b"].index_of("b"), [true, false].index_of(false), ["a"].count("b"))
print(xs.empty?, xs.reverse.join(","), xs.join(" "), [1.5, 2.0].join("-"), [true, false].join, ["a", "b"].join(", "))
print(xs.take(2).join(","), xs.take(99).join(","), "[" + xs.take(0).join(",") + "]")
print(xs.drop(2).join(","), "[" + xs.drop(99).join(",") + "]")
print(xs.slice(1, 3).join(","), xs.slice(3).join(","), xs.slice(-2).join(","), xs.slice(1, -1).join(","))
print("[" + xs.slice(9).join(",") + "]", xs.slice(-99, 2).join(","), "[" + xs.slice(3, 1).join(",") + "]")
print((xs + [9, 2]).join(","), xs.length)

# There may be nothing to give.
print(xs.min ?? 0, xs.max ?? 0, xs.first ?? 0, xs.last ?? 0)
print(["b", "a"].min, [2.5, 1.5, 2.0].max, [xs.length, 3].min)
xs.clear
print(xs.length, xs.empty?, xs.first == nil, xs.last == nil, xs.min == nil, xs.max == nil, xs.first ?? 7)
xs.push(8)
print(xs.first ?? 0, xs.last ?? 0)

# The new array is another one, and what it holds is the same.
rows = [[1, 2], [3, 4]]
turned = rows.reverse
turned.push([5])
turned[0][0] = 30
print(rows.length, rows[1][0], turned.length)

words = "the cat and the dog".split(" ")
print(words.sort.join(" "), words.map { |w| w.capitalize }.join(" "), words.filter { |w| w.length == 3 }.length)
print(words.map { |w| w.length }.join("+"), words.index_of("and"))
