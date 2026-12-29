struct Tag
  name: String
end

print(1.0, 0.1 + 0.2, 1e21, 1e-7, 0.1.to_f32, -1.0 / 0.0)
print(["a"], {"k" => [1.5]}, Tag.new("a"), ["a\n"].inspect)
