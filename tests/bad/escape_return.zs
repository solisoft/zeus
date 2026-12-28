def label(n: Int) -> String
  arena
    text = "n=#{n}"
    return text  #! E0301
  end
end

print(label(1))
