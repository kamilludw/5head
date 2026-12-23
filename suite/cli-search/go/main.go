package main

import (
	"bytes"
	"fmt"
	"io/fs"
	"log"
	"os"
	"slices"
	"strings"
)

var words = []string{"battery", "error", "offline", "overheated", "reboot", "retry", "signature", "timeout"}

type wordCount struct{ times, files int }

type search struct {
	found         []string
	counts        []wordCount // one per word
	files, binary int
}

// listFiles returns slash-separated paths, in no particular order.
func listFiles(tree fs.FS) ([]string, error) {
	var files []string
	err := fs.WalkDir(tree, ".", func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if path != "." && strings.HasPrefix(entry.Name(), ".") {
			if entry.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if entry.Type().IsRegular() {
			files = append(files, path)
		}
		return nil
	})
	return files, err
}

// isWordByte reports whether c is an ASCII letter, a digit or an underscore.
func isWordByte(c byte) bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_'
}

// countWord returns how often word stands alone in line.
func countWord(line, word string) int {
	count := 0
	for from := 0; ; {
		at := strings.Index(line[from:], word)
		if at == -1 {
			return count
		}
		start, end := from+at, from+at+len(word)
		if (start == 0 || !isWordByte(line[start-1])) && (end == len(line) || !isWordByte(line[end])) {
			count++
		}
		from = end
	}
}

func (s *search) addFile(path string, content []byte) {
	if bytes.IndexByte(content, 0) != -1 {
		s.binary++
		return
	}
	s.files++
	inFile := make([]int, len(words))
	n := 0
	for line := range strings.SplitSeq(string(content), "\n") {
		n++
		isFound := false
		for w, word := range words {
			if times := countWord(line, word); times > 0 {
				inFile[w] += times
				isFound = true
			}
		}
		if isFound {
			s.found = append(s.found, fmt.Sprintf("%s:%d: %s", path, n, line))
		}
	}
	for w, times := range inFile {
		if times > 0 {
			s.counts[w].times += times
			s.counts[w].files++
		}
	}
}

func (s *search) report() string {
	var out strings.Builder
	for _, line := range s.found {
		fmt.Fprintln(&out, line)
	}
	fmt.Fprintln(&out)
	for w, count := range s.counts {
		fmt.Fprintf(&out, "%-10s %6d times in %d files\n", words[w], count.times, count.files)
	}
	fmt.Fprintf(&out, "%d files searched, %d binary, %d lines found\n", s.files, s.binary, len(s.found))
	return out.String()
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 2 {
		log.Fatal("usage: cli-search <directory>")
	}
	tree := os.DirFS(os.Args[1])
	paths, err := listFiles(tree)
	if err != nil {
		log.Fatal(err)
	}
	slices.Sort(paths)
	s := search{counts: make([]wordCount, len(words))}
	for _, path := range paths {
		content, err := fs.ReadFile(tree, path)
		if err != nil {
			log.Fatal(err)
		}
		s.addFile(path, content)
	}
	fmt.Print(s.report())
}
