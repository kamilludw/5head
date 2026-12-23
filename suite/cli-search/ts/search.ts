const WORDS = ['battery', 'error', 'offline', 'overheated', 'reboot', 'retry', 'signature', 'timeout']

type WordCount = { word: string; times: number; files: number }

/** Whether a character code is an ASCII letter, a digit or an underscore. */
function isWordCode(code: number): boolean {
  return (code >= 97 && code <= 122) || (code >= 65 && code <= 90) || (code >= 48 && code <= 57) || code === 95
}

/** How often `word` stands alone in `line`. */
function countWord(line: string, word: string): number {
  let count = 0
  for (let at = line.indexOf(word); at !== -1; at = line.indexOf(word, at + word.length)) {
    // Beyond the ends of the line the code is NaN.
    if (!isWordCode(line.charCodeAt(at - 1)) && !isWordCode(line.charCodeAt(at + word.length))) count++
  }
  return count
}

export class Search {
  readonly found: string[] = []
  readonly counts: WordCount[] = WORDS.map((word) => ({ word, times: 0, files: 0 }))
  files = 0
  binary = 0

  addFile(path: string, content: Buffer): void {
    if (content.includes(0)) {
      this.binary++
      return
    }
    this.files++
    const inFile = WORDS.map(() => 0)
    for (const [n, line] of content.toString('utf8').split('\n').entries()) {
      let isFound = false
      for (const [w, word] of WORDS.entries()) {
        const times = countWord(line, word)
        if (times === 0) continue
        inFile[w]! += times
        isFound = true
      }
      if (isFound) this.found.push(`${path}:${n + 1}: ${line}`)
    }
    for (const [w, times] of inFile.entries()) {
      if (times === 0) continue
      this.counts[w]!.times += times
      this.counts[w]!.files++
    }
  }

  report(): string {
    const counts = this.counts.map(({ word, times, files }) => `${word.padEnd(10)} ${String(times).padStart(6)} times in ${files} files`)
    const total = `${this.files} files searched, ${this.binary} binary, ${this.found.length} lines found`
    return [...this.found, '', ...counts, total].join('\n')
  }
}
