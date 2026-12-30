def product(a: Float32[], b: Float32[], n: Int) -> Float32[]
  let c: Float32[] = Array.new(n * n, 0)
  parallel for i in 0...n
    for k in 0...n
      x = a[i * n + k]
      for j in 0...n
        c[i * n + j] += x * b[k * n + j]
      end
    end
  end
  c
end

print(product([1, 2, 3, 4], [5, 6, 7, 8], 2))
