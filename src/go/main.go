package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"regexp"
	"runtime"
	"strings"
	"time"
)

const pattern = `\"TSLA.*?\"`

type result struct {
	Case        string    `json:"case"`
	Engine      string    `json:"engine"`
	Version     string    `json:"version"`
	Lines       int       `json:"lines"`
	ReadMS      float64   `json:"read_ms"`
	IterationMS []float64 `json:"iteration_ms"`
	AvgMS       float64   `json:"avg_ms"`
	Matches     int64     `json:"matches"`
}

func readLines(path string) ([]string, float64, error) {
	start := time.Now()
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, 0, err
	}
	text := strings.TrimSuffix(string(data), "\n")
	if text == "" {
		return []string{}, float64(time.Since(start).Nanoseconds()) / 1e6, nil
	}
	return strings.Split(text, "\n"), float64(time.Since(start).Nanoseconds()) / 1e6, nil
}

func matchLines(lines []string, re *regexp.Regexp) int64 {
	var matches int64
	for _, line := range lines {
		if re.MatchString(line) {
			matches++
		}
	}
	return matches
}

func main() {
	caseName := flag.String("case", "", "benchmark case")
	dataPath := flag.String("data", "", "data file")
	expected := flag.Int64("expected", -1, "expected matches")
	iterations := flag.Int("iterations", 0, "timed iterations")
	warmup := flag.Int("warmup", 0, "warmup iterations")
	flag.Parse()

	if *caseName != "go-regexp" || *dataPath == "" || *expected < 0 || *iterations <= 0 || *warmup < 0 {
		fmt.Fprintln(os.Stderr, "usage: bench --case go-regexp --data PATH --expected N --iterations N --warmup N")
		os.Exit(2)
	}

	lines, readMS, err := readLines(*dataPath)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}

	re := regexp.MustCompile(pattern)
	for i := 0; i < *warmup; i++ {
		matches := matchLines(lines, re)
		if matches != *expected {
			fmt.Fprintf(os.Stderr, "warmup match mismatch: %d != %d\n", matches, *expected)
			os.Exit(1)
		}
	}

	iterationMS := make([]float64, 0, *iterations)
	var lastMatches int64
	for i := 0; i < *iterations; i++ {
		start := time.Now()
		lastMatches = matchLines(lines, re)
		ms := float64(time.Since(start).Nanoseconds()) / 1e6
		if lastMatches != *expected {
			fmt.Fprintf(os.Stderr, "match mismatch: %d != %d\n", lastMatches, *expected)
			os.Exit(1)
		}
		iterationMS = append(iterationMS, ms)
	}

	var totalMS float64
	for _, value := range iterationMS {
		totalMS += value
	}

	output := result{
		Case:        *caseName,
		Engine:      "Go regexp",
		Version:     runtime.Version(),
		Lines:       len(lines),
		ReadMS:      readMS,
		IterationMS: iterationMS,
		AvgMS:       totalMS / float64(len(iterationMS)),
		Matches:     lastMatches,
	}
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(output); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
