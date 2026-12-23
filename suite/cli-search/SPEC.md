# cli-search

Searches a tree of small files for eight words. Most of the work is many short file system calls: list, open, read, close.

- `cli-search <directory>`. `make-input.ts` writes the input to `out/cli-search/tree`; it is the same every time: 2,000 files of up to 90 lines (about 5 MB) in directories up to four deep. Some directories and files start with a dot, some files are binary, some are empty, and some lines have text outside ASCII.
- The words are fixed: `battery`, `error`, `offline`, `overheated`, `reboot`, `retry`, `signature`, `timeout`.
- The program lists the tree recursively and leaves out every directory and file whose name starts with a dot. It sorts the paths, relative to the directory and with `/` between names, by byte. So `north-east/a.log` comes before `north.txt`, and that before `north/a.log`.
- Each file is read whole, one after the other, with synchronous calls. A file with a zero byte in it is binary and is skipped. The rest is UTF-8.
- A word is found where it stands with no ASCII letter, digit or underscore directly before or after it; upper and lower case differ. `retry-after` has the word `retry`, `retry_count` and `errors` have none.
- Output: a line `path:line: text` for every line with at least one of the words, lines counted from 1. Then an empty line, and per word, in the order above, how often it occurs and in how many files. Last, how many files were searched, how many were binary and how many lines were found.

## Bun's own library

`Bun.Glob` lists the tree; it leaves out names that start with a dot by itself. `Bun.file` reads the files, one after the other as well, but asynchronously: Bun's own library has no synchronous read. Finding the words is the same code.
