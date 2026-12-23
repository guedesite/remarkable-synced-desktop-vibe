// The link to the PC.
//
// The interface opens a WebSocket to this relay (127.0.0.1:7780) and keeps it
// for its whole life. The relay opens its own WebSocket to the PC and is the
// only one that decides when to give up and reconnect:
//
//   - every route (USB, Tailscale) is tried at the same time, with a short head
//     start for the one that worked last: a dead route costs nothing;
//   - an attempt is never cut short because a timer fired (on 4G, Tailscale can
//     need several seconds before the first byte);
//   - a silent link is first reported as "slow". After suspectAfter a second
//     connection is opened next to it, and replaces it only if it answers
//     while the first one is still silent;
//   - messages are compressed between the PC and the tablet (Qt's WebSocket
//     cannot do that itself).
//
// What happens is told to the interface with {"t":"link", "state": ...}:
//
//	connecting  attempt, since, error (why the previous attempt failed)
//	up          route, ms (round trip)
//	slow        route, silent (seconds without an answer)
package main

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
)

const (
	maxMessage = 64 << 20
	dialLimit  = 30 * time.Second
	headStart  = 500 * time.Millisecond // before the other routes are tried too
)

// Variables, not constants: the tests shorten them.
var (
	pingEvery    = 5 * time.Second
	slowAfter    = 4 * time.Second
	suspectAfter = 12 * time.Second
	deadAfter    = 60 * time.Second
)

// countConn notes when the PC was last heard.
type countConn struct {
	net.Conn
	last *atomic.Int64
}

func (c countConn) Read(b []byte) (int, error) {
	n, err := c.Conn.Read(b)
	if n > 0 {
		c.last.Store(time.Now().UnixNano())
	}
	return n, err
}

// pcLink is one open WebSocket to the PC.
type pcLink struct {
	ws    *websocket.Conn
	route Route
	last  *atomic.Int64
}

func (l *pcLink) silent() time.Duration { return time.Since(time.Unix(0, l.last.Load())) }

func dialWS(ctx context.Context, r Route) (*pcLink, error) {
	last := &atomic.Int64{}
	tr := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		c, err := dialRoute(ctx, r)
		if err != nil {
			return nil, err
		}
		return countConn{c, last}, nil
	}}
	ws, resp, err := websocket.Dial(ctx, "ws://pc/ws", &websocket.DialOptions{
		// in a header, not in the address: addresses end up in error messages
		HTTPHeader:      http.Header{"Authorization": {"Bearer " + loadConfig().Token}},
		HTTPClient:      &http.Client{Transport: tr},
		CompressionMode: websocket.CompressionContextTakeover,
	})
	if err != nil {
		if resp != nil && (resp.StatusCode == 401 || resp.StatusCode == 403) {
			return nil, errRefused
		}
		return nil, err
	}
	ws.SetReadLimit(maxMessage)
	last.Store(time.Now().UnixNano())
	return &pcLink{ws, r, last}, nil
}

var (
	errRefused = errors.New("refused by the PC")
	errNoRoute = errors.New("no route configured")
	errNoCable = errors.New("cable not connected")
)

// race runs dial on every usable route. The first success wins and the others
// are cancelled. drop closes a result that arrived too late.
func race[T any](ctx context.Context, dial func(context.Context, Route) (T, error), drop func(T)) (T, Route, error) {
	var zero T
	routes := orderedRoutes()
	if len(routes) == 0 {
		return zero, Route{}, errNoRoute
	}
	ctx2, cancel := context.WithCancel(ctx)
	type result struct {
		v   T
		r   Route
		err error
	}
	ch := make(chan result, len(routes))
	go func() {
		// next: closed as soon as the previous route failed
		var prev chan struct{}
		for i, r := range routes {
			if i > 0 {
				select {
				case <-time.After(headStart):
				case <-prev:
				case <-ctx2.Done():
				}
			}
			failed := make(chan struct{})
			prev = failed
			go func(r Route) {
				v, err := dial(ctx2, r)
				if err != nil {
					close(failed)
				}
				ch <- result{v, r, err}
			}(r)
		}
	}()
	errs := map[string]error{}
	for n := 0; n < len(routes); n++ {
		x := <-ch
		if x.err == nil {
			left := len(routes) - n - 1
			go func() {
				// A WebSocket lives on after its dial context: cancelling only stops the losers.
				cancel()
				for ; left > 0; left-- {
					if y := <-ch; y.err == nil {
						drop(y.v)
					}
				}
			}()
			setRoute(x.r.Name, nil)
			return x.v, x.r, nil
		}
		errs[x.r.Name] = x.err
	}
	cancel()
	err := explain(routes, errs)
	setRoute("", err)
	return zero, Route{}, err
}

// explain keeps the error of the route that matters: when the cable is simply
// not there, what counts is why Tailscale failed.
func explain(routes []Route, errs map[string]error) error {
	var kept []string
	for _, r := range routes {
		e := errs[r.Name]
		if e == nil || errors.Is(e, errNoCable) && len(routes) > 1 {
			continue
		}
		kept = append(kept, humanError(r, e))
	}
	if len(kept) == 0 {
		return errors.New("câble USB non branché")
	}
	// the most distant route is the last one configured, and the most telling
	return errors.New(kept[len(kept)-1])
}

func humanError(r Route, err error) string {
	s := strings.ToLower(err.Error())
	via := r.Name
	if via == "tailscale" {
		via = "Tailscale"
	} else if via == "usb" {
		via = "USB"
	}
	switch {
	case errors.Is(err, errRefused):
		return via + " : le PC refuse le jeton de la tablette"
	case errors.Is(err, errNoCable):
		return "câble USB non branché"
	case r.Socks != "" && strings.Contains(s, "dial tcp "+r.Socks) || strings.Contains(s, "socks connect") && strings.Contains(s, r.Socks+": connect: connection refused"):
		return "Tailscale est arrêté sur la tablette"
	case strings.Contains(s, "general socks server failure"):
		return "Tailscale n'arrive pas à joindre le PC (réseau coupé ou PC éteint)"
	case strings.Contains(s, "network is unreachable"), strings.Contains(s, "network unreachable"):
		return via + " : la tablette n'a pas de réseau"
	case strings.Contains(s, "deadline"), strings.Contains(s, "timeout"), strings.Contains(s, "timed out"):
		return via + " : le PC ne répond pas (réseau lent, ou PC éteint)"
	case strings.Contains(s, "eof"), strings.Contains(s, "reset"), strings.Contains(s, "wsarecv"):
		return via + " : liaison coupée pendant l'ouverture"
	case strings.Contains(s, "refused"):
		return via + " : PC joint, mais le service Paper Desk n'y tourne pas"
	case strings.Contains(s, "host unreachable"), strings.Contains(s, "no route"):
		return via + " : PC introuvable sur le réseau"
	}
	// only the cause, not the chain of what was being attempted
	return via + " : liaison coupée (" + s[strings.LastIndex(s, ": ")+1:] + ")"
}

// ---------------------------------------------------------------- one interface

// front is one interface connected to the relay.
type front struct {
	ws    *websocket.Conn
	ctx   context.Context
	wmu   sync.Mutex
	mu    sync.Mutex
	link  *pcLink
	state map[string]any // last "link" message
	retry chan struct{}
}

var fronts sync.Map // *front -> true

func (f *front) send(b []byte) error {
	f.wmu.Lock()
	defer f.wmu.Unlock()
	ctx, cancel := context.WithTimeout(f.ctx, 20*time.Second)
	defer cancel()
	return f.ws.Write(ctx, websocket.MessageText, b)
}

func (f *front) sendJSON(v any) {
	if b, err := json.Marshal(v); err == nil {
		f.send(b)
	}
}

func (f *front) setState(m map[string]any) {
	m["t"] = "link"
	f.sendJSON(m)
}

func (f *front) current() *pcLink {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.link
}

func (f *front) setLink(l *pcLink) (old *pcLink) {
	f.mu.Lock()
	defer f.mu.Unlock()
	old, f.link = f.link, l
	return old
}

// broadcast tells every open interface something (download progress).
func broadcast(v any) {
	fronts.Range(func(k, _ any) bool { k.(*front).sendJSON(v); return true })
}

func handleFront(w http.ResponseWriter, r *http.Request) {
	// The PC checked this token when the relay was a plain pipe. Now the relay
	// logs in with its own copy, so it must check: other programs of the
	// tablet can reach 127.0.0.1 too.
	if t := loadConfig().Token; t == "" || r.URL.Query().Get("token") != t {
		http.Error(w, "bad token", 401)
		return
	}
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true, CompressionMode: websocket.CompressionDisabled})
	if err != nil {
		return
	}
	ws.SetReadLimit(maxMessage)
	ctx, cancel := context.WithCancel(context.Background())
	f := &front{ws: ws, ctx: ctx, retry: make(chan struct{}, 1)}
	fronts.Store(f, true)
	defer func() {
		fronts.Delete(f)
		cancel()
		if l := f.setLink(nil); l != nil {
			l.ws.CloseNow()
		}
		ws.CloseNow()
	}()
	go f.keepLinked()
	for {
		typ, b, err := ws.Read(ctx)
		if err != nil {
			return
		}
		if typ == websocket.MessageText {
			f.fromInterface(b)
		}
	}
}

func (f *front) fromInterface(b []byte) {
	var m struct {
		T   string `json:"t"`
		Rid string `json:"rid"`
	}
	json.Unmarshal(b, &m)
	if m.T == "link.retry" {
		select {
		case f.retry <- struct{}{}:
		default:
		}
		return
	}
	l := f.current()
	if l == nil {
		if m.Rid != "" && m.T != "res" {
			f.sendJSON(map[string]any{"t": "res", "rid": m.Rid, "error": "hors ligne", "offline": true})
		}
		return
	}
	// A write only blocks when the network has stopped taking data: the
	// watcher (pump) replaces the link in that case.
	ctx, cancel := context.WithTimeout(f.ctx, deadAfter)
	defer cancel()
	if err := l.ws.Write(ctx, websocket.MessageText, b); err != nil {
		l.ws.CloseNow()
	}
}

func (f *front) dial(ctx context.Context) (*pcLink, error) {
	ctx, cancel := context.WithTimeout(ctx, dialLimit)
	defer cancel()
	l, _, err := race(ctx, dialWS, func(l *pcLink) { l.ws.CloseNow() })
	return l, err
}

// keepLinked owns the connection to the PC until the interface goes away.
func (f *front) keepLinked() {
	attempt, lastErr := 0, ""
	down := time.Now()
	var next *pcLink
	for f.ctx.Err() == nil {
		l := next
		next = nil
		if l == nil {
			attempt++
			f.setState(map[string]any{"state": "connecting", "attempt": attempt, "since": down.UnixMilli(), "error": lastErr})
			var err error
			l, err = f.dial(f.ctx)
			if err != nil {
				lastErr = err.Error()
				if tabletWifi.carrier() == "0" {
					lastErr = "la tablette n'est pas connectée au Wi-Fi"
				}
				log.Printf("link: attempt %d: %v", attempt, err)
				wait := time.Duration(min(attempt, 5)) * time.Second
				f.setState(map[string]any{"state": "connecting", "attempt": attempt, "since": down.UnixMilli(), "error": lastErr, "retryIn": wait.Milliseconds()})
				select {
				case <-time.After(wait):
				case <-f.retry:
				case <-f.ctx.Done():
				}
				continue
			}
		}
		log.Printf("link: up via %s (attempt %d, %.1fs)", l.route.Name, attempt, time.Since(down).Seconds())
		attempt, lastErr = 0, ""
		f.setLink(l)
		f.setState(map[string]any{"state": "up", "route": l.route.Name, "fresh": true})
		next = f.pump(l)
		f.setLink(nil)
		l.ws.CloseNow()
		down = time.Now()
		if f.ctx.Err() == nil {
			log.Printf("link: lost (%s), replaced: %v", l.route.Name, next != nil)
			f.setState(map[string]any{"state": "connecting", "attempt": 0, "since": down.UnixMilli(), "error": ""})
		}
	}
	if next != nil {
		next.ws.CloseNow()
	}
}

// pump forwards the PC's messages until the link is lost. It returns a
// connection already open to take over, if there is one.
func (f *front) pump(l *pcLink) *pcLink {
	ctx, cancel := context.WithCancel(f.ctx)
	defer cancel()
	lost := make(chan struct{})
	go func() {
		defer close(lost)
		for {
			typ, b, err := l.ws.Read(ctx)
			if err != nil {
				return
			}
			if typ == websocket.MessageText && f.send(b) != nil {
				return
			}
		}
	}()
	rtt := make(chan time.Duration, 1)
	pinging := atomic.Bool{}
	ping := func() {
		if !pinging.CompareAndSwap(false, true) {
			return
		}
		go func() {
			defer pinging.Store(false)
			pc, stop := context.WithTimeout(ctx, deadAfter)
			defer stop()
			t0 := time.Now()
			if l.ws.Ping(pc) == nil {
				select {
				case rtt <- time.Since(t0):
				default:
				}
			}
		}()
	}
	spare := make(chan *pcLink, 1)
	dialing := false
	openSpare := func() {
		if dialing {
			return
		}
		dialing = true
		go func() {
			n, err := f.dial(ctx)
			if err != nil {
				n = nil
			}
			spare <- n
		}()
	}
	defer func() {
		if dialing { // a spare that arrives after the end is not needed
			go func() {
				if n := <-spare; n != nil {
					n.ws.CloseNow()
				}
			}()
		}
	}()
	ping()
	lastPing, slow, asleep := time.Now(), false, false
	wall := time.Now().Round(0)
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	for {
		select {
		case <-lost:
			return nil
		case d := <-rtt:
			f.setState(map[string]any{"state": "up", "route": l.route.Name, "ms": d.Milliseconds()})
			slow = false
		case <-f.retry:
			openSpare()
		case n := <-spare:
			dialing = false
			if n == nil {
				continue
			}
			if l.silent() > slowAfter || asleep {
				return n
			}
			n.ws.CloseNow() // the first link woke up meanwhile
		case <-tick.C:
			// The tablet slept: the clock jumped. The PC has most likely
			// dropped this link, so prepare another one at once.
			now := time.Now().Round(0)
			if now.Sub(wall) > 10*time.Second {
				log.Printf("link: woke up after %.0fs", now.Sub(wall).Seconds())
				l.last.Store(now.Add(-slowAfter).UnixNano())
				asleep = true
				openSpare()
			}
			wall = now
			if time.Since(lastPing) >= pingEvery {
				lastPing = time.Now()
				ping()
			}
			s := l.silent()
			if s < slowAfter {
				asleep = false
			}
			// Without traffic the PC is only heard once per ping.
			if s > pingEvery+slowAfter {
				slow = true
				f.setState(map[string]any{"state": "slow", "route": l.route.Name, "silent": int(s.Seconds())})
			} else if slow {
				slow = false
				f.setState(map[string]any{"state": "up", "route": l.route.Name})
			}
			if s > suspectAfter {
				openSpare()
			}
			if s > deadAfter {
				return nil
			}
		}
	}
}

func relayLoop() {
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", handleFront)
	if err := http.ListenAndServe(relayAddr, mux); err != nil {
		log.Printf("relay: %v", err)
	}
}
