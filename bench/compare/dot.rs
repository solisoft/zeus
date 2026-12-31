fn dot(a: &[i64], b: &[i64]) -> i64 {
    let mut total = 0;
    for i in 0..a.len() {
        total += a[i] * b[i];
    }
    total
}

fn main() {
    let n = 4096;
    let mut a = vec![0; n];
    let mut b = vec![0; n];
    for i in 0..n {
        a[i] = (i % 7) as i64;
        b[i] = (i % 11) as i64;
    }
    let mut sum = 0;
    for r in 0..100_000 {
        a[r % n] = (r % 5) as i64;
        sum += dot(&a, &b);
    }
    println!("{sum}");
}
