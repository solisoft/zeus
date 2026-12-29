export def words(path: String) -> Int
  File.read(path).split.length
end

export def save(path: String, text: String)
  File.write(path, text)
end

export def stop -> Int
  exit(3)
  4
end

export def arguments -> Int
  System.argv.length
end
