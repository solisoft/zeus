fn main() {
    let n: usize = 50_000_000;
    let mut flags = vec![true; n + 1];
    let mut count = 0usize;
    for i in 2..=n {
        if flags[i] {
            count += 1;
            let mut j = i * i;
            while j <= n {
                flags[j] = false;
                j += i;
            }
        }
    }
    println!("{count}");
}
