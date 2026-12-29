xs = [1, 2, 3]
print(xs.take(9), xs.slice(-2), xs.slice(2, 9), xs.slice(5, 6), xs.drop(-1) rescue [0])
print("héllo".substring(3, 99), "héllo".substring(-2), "a".byteslice(1, 5) == "")
print("12abc".to_i, " 42 ".to_i, int("12abc") rescue -1)
print("a,,b,".split(",").inspect, "".split(",").inspect, "a b".split.inspect)
print(2.5.round, (-2.5).round, 1.005.round(2), "ab".lpad(4, "-"), "ab".lpad(1))
