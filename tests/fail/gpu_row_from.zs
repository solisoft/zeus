# fails: `(g * most + from + t) * wide + i` goes out of the `wide * most` elements that each turn has: two turns would write the same element at 3:3
def keep_rows(rows: Float32[], most: Int, wide: Int, from: Int, count: Int)
  gpu for g in 0...rows.length / (most * wide)
    for t in 0...count
      for i in 0...wide
        rows[(g * most + from + t) * wide + i] = g.to_f32
      end
    end
  end
end

let rows: Float32[] = Array.new(3 * 8 * 4, 0)
keep_rows(rows, 8, 4, 5, 3)
keep_rows(rows, 8, 4, 6, 3)
