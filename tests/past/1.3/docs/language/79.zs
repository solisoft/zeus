def product(a: Float32[], b: Float32[], n: Int) -> Float32[]
  let c: Float32[] = Array.new(n * n, 0)
  gpu for i in 0...n
    for j in 0...n
      let sum: Float32 = 0
      for k in 0...n
        sum += a[i * n + k] * b[k * n + j]
      end
      c[i * n + j] = sum
    end
  end
  c
end

print(product([1, 2, 3, 4], [5, 6, 7, 8], 2))
