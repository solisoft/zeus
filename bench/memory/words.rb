# frozen_string_literal: true

# The same work as `bench/words.zs`, written as one writes it in Ruby.
total = 0
3_000_000.times do |i|
  line = "id #{i} qty #{i % 97} ok"
  line.split(" ").each { |word| total += word.to_i }
end
puts total
