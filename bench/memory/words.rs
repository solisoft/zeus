// The same work as `bench/words.zs`, written as one writes it in Rust.
fn main() {
    let mut total: i64 = 0;
    for i in 0..3_000_000i64 {
        let line = format!("id {} qty {} ok", i, i % 97);
        let words: Vec<&str> = line.split(' ').collect();
        for word in &words {
            total += word.parse::<i64>().unwrap_or(0);
        }
    }
    println!("{total}");
}
