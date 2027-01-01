// The same work as `bench/words.zs`, written as one writes it in Go.
package main

import (
	"fmt"
	"strconv"
	"strings"
)

func main() {
	var total int64
	for i := int64(0); i < 3_000_000; i++ {
		line := "id " + strconv.FormatInt(i, 10) + " qty " + strconv.FormatInt(i%97, 10) + " ok"
		for _, word := range strings.Split(line, " ") {
			n, err := strconv.ParseInt(word, 10, 64)
			if err == nil {
				total += n
			}
		}
	}
	fmt.Println(total)
}
