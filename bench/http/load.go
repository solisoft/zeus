// Fixed concurrency, one outstanding request per persistent HTTP/1.1 connection.
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"strconv"
	"sync"
	"time"
)

func main() {
	url, path := os.Args[1], os.Args[2]
	clients, err := strconv.Atoi(os.Args[3])
	if err != nil || clients < 1 {
		panic("invalid concurrency")
	}
	duration, err := time.ParseDuration(os.Args[4])
	if err != nil || duration <= 0 {
		panic("invalid duration")
	}
	method := "GET"
	var payload []byte
	expected := int64(1)
	if path != "/health" {
		method = "POST"
		prices := make([]int64, 4096)
		expected = 0
		for i := range prices {
			prices[i] = 10000 + int64((i*i+37*i)%997)
			switch path {
			case "/total":
				expected += prices[i]
			case "/risk":
				for j := max(0, i-128); j < i; j++ {
					delta := prices[i] - prices[j]
					expected += delta * delta
				}
			default:
				panic("unknown path")
			}
		}
		payload, err = json.Marshal(map[string][]int64{"prices": prices})
		if err != nil {
			panic(err)
		}
	}
	var ready, done sync.WaitGroup
	ready.Add(clients)
	done.Add(clients)
	startGate := make(chan struct{})
	samples := make([][]int64, clients)
	var stop time.Time
	for id := 0; id < clients; id++ {
		go func(id int) {
			defer done.Done()
			transport := &http.Transport{DisableCompression: true}
			defer transport.CloseIdleConnections()
			client := http.Client{Transport: transport, Timeout: 5 * time.Second}
			request := func() int64 {
				req, err := http.NewRequest(method, url+path, bytes.NewReader(payload))
				if err != nil {
					panic(err)
				}
				if method == "POST" {
					req.Header.Set("Content-Type", "application/json")
				}
				t := time.Now()
				res, err := client.Do(req)
				if err != nil {
					panic(err)
				}
				body, err := io.ReadAll(res.Body)
				res.Body.Close()
				latency := time.Since(t).Nanoseconds()
				var result struct{ Value *int64 }
				if err != nil || res.StatusCode != 200 || res.Close || json.Unmarshal(body, &result) != nil || result.Value == nil || *result.Value != expected {
					panic(fmt.Sprintf("%s status=%d close=%t expected=%d body=%.200s", path, res.StatusCode, res.Close, expected, body))
				}
				return latency
			}
			for end := time.Now().Add(500 * time.Millisecond); time.Now().Before(end); {
				request()
			}
			ready.Done()
			<-startGate
			var local []int64
			for time.Now().Before(stop) {
				local = append(local, request())
			}
			samples[id] = local
		}(id)
	}
	ready.Wait()
	start := time.Now()
	stop = start.Add(duration)
	close(startGate)
	done.Wait()
	elapsed := time.Since(start).Seconds()
	var times []int64
	for _, s := range samples {
		times = append(times, s...)
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	percentile := func(p int) float64 { return float64(times[(len(times)*p-1)/100]) / 1e6 }
	json.NewEncoder(os.Stdout).Encode(map[string]any{"requests": len(times), "seconds": elapsed, "rps": float64(len(times)) / elapsed, "p50_ms": percentile(50), "p95_ms": percentile(95), "p99_ms": percentile(99), "bytes_in": len(payload), "expected": expected})
}
