fn main() {
    let mut total = 0i64;
    for y in 0..600 {
        for x in 0..1000 {
            let a = x as f64 * 3.0 / 1000.0 - 2.0;
            let b = y as f64 * 2.0 / 600.0 - 1.0;
            let (mut u, mut v) = (0.0, 0.0);
            let mut i = 0i64;
            while i < 100 && u * u + v * v <= 4.0 {
                let t = u * u - v * v + a;
                v = 2.0 * u * v + b;
                u = t;
                i += 1;
            }
            total += i;
        }
    }
    println!("{total}");
}
