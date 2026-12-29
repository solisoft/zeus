# The names of the types of the language are taken.
struct Void  #! E0207
  a: Int
end
struct Fn  #! E0207
  a: Int
end
struct Int8  #! E0207
  a: Int
end
# These three have functions, and are not types.
struct Math
  a: Int
end
struct File
  a: Int
end
struct System
  a: Int
end
print(Math.new(1), File.new(2), System.new(3))
