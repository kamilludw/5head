use std::error::Error;
use std::fmt::{self, Write};
use std::fs;
use std::path::Path;

#[rustfmt::skip]
const WORDS: [&str; 8] = ["battery", "error", "offline", "overheated", "reboot", "retry", "signature", "timeout"];

#[derive(Default)]
struct WordCount {
    times: usize,
    files: usize,
}

#[derive(Default)]
struct Search {
    found: Vec<String>,
    /// One per word.
    counts: [WordCount; WORDS.len()],
    files: usize,
    binary: usize,
}

/// Adds the paths below `directory`, with `/` between names, in no particular order.
fn list_files(directory: &Path, prefix: &str, files: &mut Vec<String>) -> Result<(), Box<dyn Error>> {
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        let name = entry.file_name().into_string().map_err(|name| format!("{name:?} is not UTF-8"))?;
        if name.starts_with('.') {
            continue;
        }
        let path = format!("{prefix}{name}");
        let kind = entry.file_type()?;
        if kind.is_dir() {
            list_files(&entry.path(), &format!("{path}/"), files)?;
        } else if kind.is_file() {
            files.push(path);
        }
    }
    Ok(())
}

/// Whether `byte` is an ASCII letter, a digit or an underscore.
fn is_word_byte(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'_'
}

/// How often `word` stands alone in `line`.
fn count_word(line: &str, word: &str) -> usize {
    let bytes = line.as_bytes();
    line.match_indices(word)
        .filter(|&(at, _)| {
            let before = at.checked_sub(1).map(|at| bytes[at]);
            let after = bytes.get(at + word.len()).copied();
            !before.is_some_and(is_word_byte) && !after.is_some_and(is_word_byte)
        })
        .count()
}

impl Search {
    fn add_file(&mut self, path: &str, content: Vec<u8>) -> Result<(), Box<dyn Error>> {
        if content.contains(&0) {
            self.binary += 1;
            return Ok(());
        }
        self.files += 1;
        let mut in_file = [0; WORDS.len()];
        for (n, line) in String::from_utf8(content)?.split('\n').enumerate() {
            let mut is_found = false;
            for (word, sum) in WORDS.iter().zip(&mut in_file) {
                let times = count_word(line, word);
                *sum += times;
                is_found |= times > 0;
            }
            if is_found {
                self.found.push(format!("{path}:{}: {line}", n + 1));
            }
        }
        for (count, times) in self.counts.iter_mut().zip(in_file) {
            if times > 0 {
                count.times += times;
                count.files += 1;
            }
        }
        Ok(())
    }

    fn report(&self) -> Result<String, fmt::Error> {
        let mut out = String::new();
        for line in &self.found {
            writeln!(out, "{line}")?;
        }
        writeln!(out)?;
        for (word, WordCount { times, files }) in WORDS.iter().zip(&self.counts) {
            writeln!(out, "{word:<10} {times:>6} times in {files} files")?;
        }
        writeln!(out, "{} files searched, {} binary, {} lines found", self.files, self.binary, self.found.len())?;
        Ok(out)
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let argument = std::env::args().nth(1).ok_or("usage: cli-search <directory>")?;
    let root = Path::new(&argument);
    let mut paths = Vec::new();
    list_files(root, "", &mut paths)?;
    paths.sort_unstable();
    let mut search = Search::default();
    for path in &paths {
        search.add_file(path, fs::read(root.join(path))?)?;
    }
    print!("{}", search.report()?);
    Ok(())
}
