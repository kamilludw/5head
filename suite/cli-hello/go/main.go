package main

import (
	"fmt"
	"log"
	"os"
)

func main() {
	log.SetFlags(0)
	if len(os.Args) != 2 {
		log.Fatal("usage: cli-hello <name>")
	}
	fmt.Printf("hello %s\n", os.Args[1])
}
