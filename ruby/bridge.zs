# The same array can be passed under two names.
export def observe(a: Bool[], b: Bool[]) -> Bool
  a[0] = !a[0]
  b[0]
end

export def ready() -> Bool
  true
end
