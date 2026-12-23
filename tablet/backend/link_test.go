package main

import (
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// link_test runs the relay against a fake PC, through a TCP proxy that
// imitates a bad mobile network.

func fakePC(t *testing.T, conns *atomic.Int32) string {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer good" {
			w.WriteHeader(401)
			return
		}
		ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionContextTakeover})
		if err != nil {
			return
		}
		conns.Add(1)
		for {
			_, b, err := ws.Read(context.Background())
			if err != nil {
				return
			}
			var m map[string]any
			json.Unmarshal(b, &m)
			out, _ := json.Marshal(map[string]any{"t": "res", "rid": m["rid"], "data": strings.Repeat("texte du terminal ", 500)})
			ws.Write(context.Background(), websocket.MessageText, out)
		}
	}))
	t.Cleanup(s.Close)
	return strings.TrimPrefix(s.URL, "http://")
}

// badNet is a proxy with a connection delay and a "frozen" switch: frozen
// connections stay open but carry nothing, as on 4G in a tunnel.
type badNet struct {
	addr   string
	delay  time.Duration
	mu     sync.Mutex
	frozen map[net.Conn]bool
	all    []net.Conn
	bytes  atomic.Int64
}

func newBadNet(t *testing.T, target string, delay time.Duration) *badNet {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	n := &badNet{addr: ln.Addr().String(), delay: delay, frozen: map[net.Conn]bool{}}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			n.mu.Lock()
			n.all = append(n.all, c)
			n.mu.Unlock()
			go func() {
				time.Sleep(n.delay)
				r, err := net.Dial("tcp", target)
				if err != nil {
					c.Close()
					return
				}
				go n.copy(c, r, c)
				n.copy(r, c, c)
			}()
		}
	}()
	return n
}

func (n *badNet) copy(dst, src, key net.Conn) {
	b := make([]byte, 32<<10)
	for {
		k, err := src.Read(b)
		if err != nil {
			dst.Close()
			return
		}
		for {
			n.mu.Lock()
			f := n.frozen[key]
			n.mu.Unlock()
			if !f {
				break
			}
			time.Sleep(10 * time.Millisecond)
		}
		n.bytes.Add(int64(k))
		dst.Write(b[:k])
	}
}

func (n *badNet) freezeOpen() {
	n.mu.Lock()
	defer n.mu.Unlock()
	for _, c := range n.all {
		n.frozen[c] = true
	}
}

func setup(t *testing.T, token string, routes ...Route) *websocket.Conn {
	configPath = filepath.Join(t.TempDir(), "config.json")
	b, _ := json.Marshal(Config{Token: token, Routes: routes})
	os.WriteFile(configPath, b, 0600)
	lastRoute = ""
	s := httptest.NewServer(http.HandlerFunc(handleFront))
	t.Cleanup(s.Close)
	c, _, err := websocket.Dial(context.Background(), s.URL+"/ws?token="+token, nil)
	if err != nil {
		t.Fatal(err)
	}
	c.SetReadLimit(maxMessage)
	t.Cleanup(func() { c.CloseNow() })
	return c
}

func waitFor(t *testing.T, c *websocket.Conn, limit time.Duration, ok func(map[string]any) bool) map[string]any {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	for {
		_, b, err := c.Read(ctx)
		if err != nil {
			t.Fatalf("not received within %v: %v", limit, err)
		}
		var m map[string]any
		json.Unmarshal(b, &m)
		if ok(m) {
			return m
		}
	}
}

func state(s string) func(map[string]any) bool {
	return func(m map[string]any) bool { return m["t"] == "link" && m["state"] == s }
}

func ask(t *testing.T, c *websocket.Conn, rid string) map[string]any {
	t.Helper()
	c.Write(context.Background(), websocket.MessageText, []byte(`{"t":"x","rid":"`+rid+`"}`))
	return waitFor(t, c, 5*time.Second, func(m map[string]any) bool { return m["rid"] == rid })
}

func TestDeadRouteCostsNothing(t *testing.T) {
	var n atomic.Int32
	dead, _ := net.Listen("tcp", "127.0.0.1:0") // accepts, never answers
	defer dead.Close()
	c := setup(t, "good", Route{Name: "usb", Addr: dead.Addr().String()}, Route{Name: "tailscale", Addr: fakePC(t, &n)})
	t0 := time.Now()
	m := waitFor(t, c, 5*time.Second, state("up"))
	if m["route"] != "tailscale" || time.Since(t0) > 2*time.Second {
		t.Fatalf("route %v after %v", m["route"], time.Since(t0))
	}
	time.Sleep(300 * time.Millisecond) // cancelling the loser must not close the winner
	ask(t, c, "a")
}

// The old interface cut every attempt after 4 s at most and so never connected.
func TestVerySlowConnectionSucceedsAtFirstAttempt(t *testing.T) {
	var n atomic.Int32
	slow := newBadNet(t, fakePC(t, &n), 6*time.Second)
	c := setup(t, "good", Route{Name: "tailscale", Addr: slow.addr})
	waitFor(t, c, 15*time.Second, state("up"))
	ask(t, c, "a")
	if n.Load() != 1 {
		t.Fatalf("%d connections instead of 1", n.Load())
	}
}

func TestFrozenLinkIsReplaced(t *testing.T) {
	pe, sl, su := pingEvery, slowAfter, suspectAfter
	pingEvery, slowAfter, suspectAfter = 500*time.Millisecond, 500*time.Millisecond, 2*time.Second
	defer func() { pingEvery, slowAfter, suspectAfter = pe, sl, su }()
	var n atomic.Int32
	bad := newBadNet(t, fakePC(t, &n), 0)
	c := setup(t, "good", Route{Name: "tailscale", Addr: bad.addr})
	waitFor(t, c, 5*time.Second, state("up"))
	ask(t, c, "a")
	bad.freezeOpen()
	waitFor(t, c, 5*time.Second, state("slow"))
	waitFor(t, c, 8*time.Second, func(m map[string]any) bool { return state("up")(m) && m["fresh"] == true })
	ask(t, c, "b")
}

func TestOfflineRequestIsAnsweredAtOnce(t *testing.T) {
	c := setup(t, "good", Route{Name: "tailscale", Addr: "127.0.0.1:1"})
	waitFor(t, c, 8*time.Second, func(m map[string]any) bool { return state("connecting")(m) && m["error"] != "" })
	if m := ask(t, c, "a"); m["offline"] != true {
		t.Fatalf("%v", m)
	}
}

func TestWrongTokenIsExplained(t *testing.T) {
	var n atomic.Int32
	c := setup(t, "bad", Route{Name: "usb", Addr: fakePC(t, &n)})
	m := waitFor(t, c, 5*time.Second, func(m map[string]any) bool { e, _ := m["error"].(string); return e != "" })
	if !strings.Contains(m["error"].(string), "jeton") {
		t.Fatalf("%v", m["error"])
	}
}

func TestTrafficIsCompressed(t *testing.T) {
	var n atomic.Int32
	net := newBadNet(t, fakePC(t, &n), 0)
	c := setup(t, "good", Route{Name: "usb", Addr: net.addr})
	waitFor(t, c, 5*time.Second, state("up"))
	before := net.bytes.Load()
	m := ask(t, c, "a")
	if used, size := net.bytes.Load()-before, len(m["data"].(string)); used > int64(size/10) {
		t.Fatalf("%d bytes for a %d byte text", used, size)
	}
}

func TestInterfaceTokenIsChecked(t *testing.T) {
	setup(t, "good", Route{Name: "usb", Addr: "127.0.0.1:1"})
	s := httptest.NewServer(http.HandlerFunc(handleFront))
	defer s.Close()
	r, err := http.Get(s.URL + "/ws?token=other")
	if err != nil {
		t.Fatal(err)
	}
	io.Copy(io.Discard, r.Body)
	if r.StatusCode != 401 {
		t.Fatalf("status %d", r.StatusCode)
	}
}
