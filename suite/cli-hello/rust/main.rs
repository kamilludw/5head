use std::error::Error;

fn main() -> Result<(), Box<dyn Error>> {
    let who = std::env::args().nth(1).ok_or("usage: cli-hello <name>")?;
    println!("hello {who}");
    Ok(())
}
