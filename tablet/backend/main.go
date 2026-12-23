// Paper Desk tablet backend.
//
// Started by AppLoad with argv[1] = the AppLoad unix socket. It gives the QML
// frontend two local services, because QML cannot use the Tailscale SOCKS5 proxy:
//
//	127.0.0.1:7780  WebSocket to the PC daemon (see link.go)
//	127.0.0.1:7781  HTTP: blob cache (works offline), status, maintenance
//
// Outgoing connections try the configured routes together: direct addresses
// (USB, LAN) and the Tailscale address through tailscaled's SOCKS5 proxy.
package main

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"golang.org/x/net/proxy"
)

const (
	relayAddr = "127.0.0.1:7780"
	httpAddr  = "127.0.0.1:7781"
)

var (
	configPath = "/home/root/.config/paperdesk/config.json"
	cacheDir   = "/home/root/.cache/paperdesk/blobs"
	appDir     = "/home/root/xovi/exthome/appload/paperdesk"
)

type Route struct {
	Addr  string `json:"addr"`  // host:port of the PC daemon
	Socks string `json:"socks"` // optional SOCKS5 proxy (tailscaled), e.g. 127.0.0.1:1055
	Name  string `json:"name"`
}

type Config struct {
	Token  string  `json:"token"`
	Routes []Route `json:"routes"`
}

var (
	cfgMu     sync.Mutex
	cfg       Config
	lastRoute string
	lastOK    time.Time
	lastErr   string
)

func loadConfig() Config {
	cfgMu.Lock()
	defer cfgMu.Unlock()
	b, err := os.ReadFile(configPath)
	if err == nil {
		var c Config
		if json.Unmarshal(b, &c) == nil {
			cfg = c
		}
	}
	return cfg
}

// orderedRoutes lists the routes to try, the last one that worked first.
func orderedRoutes() []Route {
	routes := append([]Route(nil), loadConfig().Routes...)
	cfgMu.Lock()
	defer cfgMu.Unlock()
	for i, r := range routes {
		if r.Name == lastRoute && i > 0 {
			routes[0], routes[i] = routes[i], routes[0]
		}
	}
	return routes
}

func setRoute(name string, err error) {
	cfgMu.Lock()
	defer cfgMu.Unlock()
	if err != nil {
		lastErr = err.Error()
		return
	}
	lastRoute, lastOK, lastErr = name, time.Now(), ""
}

// dialPC opens a TCP connection to the PC by the quickest route.
func dialPC(ctx context.Context) (net.Conn, Route, error) {
	return race(ctx, dialRoute, func(c net.Conn) { c.Close() })
}

// cableIn tells whether an interface that is up has an address next to ip.
// Without it, a packet for the USB address would leave by the Wi-Fi.
func cableIn(ip net.IP) bool {
	ifs, _ := net.Interfaces()
	for _, i := range ifs {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagRunning == 0 {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			if n, ok := a.(*net.IPNet); ok && n.Contains(ip) {
				return true
			}
		}
	}
	return false
}

func dialRoute(ctx context.Context, r Route) (net.Conn, error) {
	if r.Socks == "" {
		if h, _, err := net.SplitHostPort(r.Addr); err == nil {
			if ip := net.ParseIP(h); ip != nil && strings.HasPrefix(h, "10.11.99.") && !cableIn(ip) {
				return nil, errNoCable
			}
		}
		d := net.Dialer{Timeout: 5 * time.Second, KeepAlive: 20 * time.Second}
		return d.DialContext(ctx, "tcp", r.Addr)
	}
	d, err := proxy.SOCKS5("tcp", r.Socks, nil, &net.Dialer{Timeout: 5 * time.Second})
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	return d.(proxy.ContextDialer).DialContext(ctx, "tcp", r.Addr)
}

// ---------------------------------------------------------------- http

var pcClient = &http.Client{
	Transport: &http.Transport{
		DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
			c, _, err := dialPC(ctx)
			return c, err
		},
		MaxIdleConns:    4,
		IdleConnTimeout: 60 * time.Second,
		// The PC may need a while to render a page. No limit on the whole
		// download: on 4G a big file is slow, not broken (see stallReader).
		ResponseHeaderTimeout: 90 * time.Second,
	},
}

// stallReader gives up when nothing arrives for a while, and reports progress.
type stallReader struct {
	r     io.ReadCloser
	timer *time.Timer
	path  string
	got   int64
	total int64
	shown time.Time
}

const stallLimit = 45 * time.Second

func newStallReader(resp *http.Response, path string) *stallReader {
	s := &stallReader{r: resp.Body, path: path, total: resp.ContentLength, shown: time.Now()}
	s.timer = time.AfterFunc(stallLimit, func() { resp.Body.Close() })
	return s
}

func (s *stallReader) Read(b []byte) (int, error) {
	n, err := s.r.Read(b)
	s.timer.Reset(stallLimit)
	s.got += int64(n)
	if time.Since(s.shown) > 700*time.Millisecond {
		s.shown = time.Now()
		s.report("")
	}
	return n, err
}

func (s *stallReader) report(state string) {
	broadcast(map[string]any{"t": "download", "path": s.path, "got": s.got, "total": s.total, "state": state})
}

func pcGet(path string) (*http.Response, error) {
	c := loadConfig()
	req, _ := http.NewRequest("GET", "http://pc"+path, nil)
	req.Header.Set("Authorization", "Bearer "+c.Token)
	return pcClient.Do(req)
}

func cachePath(key string) string {
	h := sha1.Sum([]byte(key))
	return filepath.Join(cacheDir, hex.EncodeToString(h[:]))
}

var fetchLocks sync.Map

// fetchBlob returns the cached file for a PC path, downloading it if needed.
func fetchBlob(pcPath string, refresh bool) (string, error) {
	p := cachePath(pcPath)
	if !refresh {
		if st, err := os.Stat(p); err == nil && st.Size() > 0 {
			return p, nil
		}
	}
	mu, _ := fetchLocks.LoadOrStore(p, &sync.Mutex{})
	mu.(*sync.Mutex).Lock()
	defer mu.(*sync.Mutex).Unlock()
	if !refresh {
		if st, err := os.Stat(p); err == nil && st.Size() > 0 {
			return p, nil
		}
	}
	resp, err := pcGet(pcPath)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 500))
		return "", fmt.Errorf("PC: %d %s", resp.StatusCode, strings.TrimSpace(string(b)))
	}
	os.MkdirAll(cacheDir, 0755)
	tmp := p + ".part"
	f, err := os.Create(tmp)
	if err != nil {
		return "", err
	}
	sr := newStallReader(resp, pcPath)
	_, err = io.Copy(f, sr)
	sr.timer.Stop()
	f.Close()
	if err != nil {
		os.Remove(tmp)
		sr.report("error")
		return "", err
	}
	sr.report("done")
	if err := os.Rename(tmp, p); err != nil {
		return "", err
	}
	if ct := resp.Header.Get("Content-Type"); ct != "" {
		os.WriteFile(p+".type", []byte(ct), 0644)
	}
	return p, nil
}

func cors(w http.ResponseWriter) {
	w.Header().Set("Access-Control-Allow-Origin", "*")
}

func handleBlob(w http.ResponseWriter, r *http.Request) {
	cors(w)
	// /blob/<pc path, including query>
	pcPath := r.URL.Path // same path on the PC: /blob/...
	if r.URL.RawQuery != "" {
		q := r.URL.Query()
		refresh := q.Get("_refresh") == "1"
		q.Del("_refresh")
		if enc := q.Encode(); enc != "" {
			pcPath += "?" + enc
		}
		p, err := fetchBlob(pcPath, refresh)
		serveFile(w, r, p, err)
		return
	}
	p, err := fetchBlob(pcPath, false)
	serveFile(w, r, p, err)
}

func serveFile(w http.ResponseWriter, r *http.Request, p string, err error) {
	if err != nil {
		http.Error(w, err.Error(), 502)
		return
	}
	if ct, e := os.ReadFile(p + ".type"); e == nil {
		w.Header().Set("Content-Type", string(ct))
	}
	http.ServeFile(w, r, p)
}

func handlePrefetch(w http.ResponseWriter, r *http.Request) {
	cors(w)
	var paths []string
	json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&paths)
	go func() {
		for _, p := range paths {
			if _, err := fetchBlob(p, false); err != nil {
				log.Printf("prefetch %s: %v", p, err)
			}
		}
	}()
	w.Write([]byte(`{"ok":true}`))
}

func handleStatus(w http.ResponseWriter, r *http.Request) {
	cors(w)
	cfgMu.Lock()
	s := map[string]any{"route": lastRoute, "lastOK": lastOK.Unix(), "error": lastErr}
	cfgMu.Unlock()
	if r.URL.Query().Get("probe") == "1" {
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		t0 := time.Now()
		c, route, err := dialPC(ctx)
		cancel()
		if err == nil {
			c.Close()
			s["route"] = route.Name
			s["ms"] = time.Since(t0).Milliseconds()
			s["error"] = ""
		} else {
			s["error"] = err.Error()
		}
	}
	s["token"] = loadConfig().Token
	s["battery"] = readBattery()
	s["cacheBytes"] = dirSize(cacheDir)
	json.NewEncoder(w).Encode(s)
}

func readBattery() map[string]any {
	out := map[string]any{}
	matches, _ := filepath.Glob("/sys/class/power_supply/*")
	for _, m := range matches {
		typ, _ := os.ReadFile(filepath.Join(m, "type"))
		cap, err := os.ReadFile(filepath.Join(m, "capacity"))
		// the device battery, not the pen ("Wireless") or the charger
		if err != nil || strings.TrimSpace(string(typ)) != "Battery" || strings.TrimSpace(string(cap)) == "" {
			continue
		}
		st, _ := os.ReadFile(filepath.Join(m, "status"))
		out["capacity"] = strings.TrimSpace(string(cap))
		out["status"] = strings.TrimSpace(string(st))
		break
	}
	return out
}

func dirSize(d string) int64 {
	var n int64
	filepath.Walk(d, func(_ string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() {
			n += info.Size()
		}
		return nil
	})
	return n
}

func handleClearCache(w http.ResponseWriter, r *http.Request) {
	cors(w)
	os.RemoveAll(cacheDir)
	os.MkdirAll(cacheDir, 0755)
	w.Write([]byte(`{"ok":true}`))
}

// handleExec runs a maintenance command on the tablet. Only reachable from
// 127.0.0.1; the frontend forwards requests that came from the authenticated
// PC daemon.
func handleExec(w http.ResponseWriter, r *http.Request) {
	cors(w)
	var req struct {
		Cmd     string `json:"cmd"`
		Timeout int    `json:"timeout"`
	}
	json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req)
	if req.Timeout <= 0 || req.Timeout > 600 {
		req.Timeout = 60
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(req.Timeout)*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "/bin/sh", "-c", req.Cmd)
	out, err := cmd.CombinedOutput()
	res := map[string]any{"output": string(out), "code": 0}
	if err != nil {
		res["error"] = err.Error()
		if ee, ok := err.(*exec.ExitError); ok {
			res["code"] = ee.ExitCode()
		} else {
			res["code"] = -1
		}
	}
	json.NewEncoder(w).Encode(res)
}

// handleUpdate downloads the app files listed by the PC (/app/manifest) and
// replaces the ones that changed. The new backend binary takes effect when
// the app is reopened.
func handleUpdate(w http.ResponseWriter, r *http.Request) {
	cors(w)
	resp, err := pcGet("/app/manifest")
	if err != nil {
		http.Error(w, err.Error(), 502)
		return
	}
	var files []struct {
		Path string `json:"path"`
		Hash string `json:"hash"`
		Mode int    `json:"mode"`
	}
	json.NewDecoder(resp.Body).Decode(&files)
	resp.Body.Close()
	changed := []string{}
	for _, f := range files {
		if strings.Contains(f.Path, "..") {
			continue
		}
		dst := filepath.Join(appDir, filepath.FromSlash(f.Path))
		if b, err := os.ReadFile(dst); err == nil {
			h := sha1.Sum(b)
			if hex.EncodeToString(h[:]) == f.Hash {
				continue
			}
		}
		fr, err := pcGet("/app/file/" + f.Path)
		if err != nil {
			http.Error(w, err.Error(), 502)
			return
		}
		data, err := io.ReadAll(fr.Body)
		fr.Body.Close()
		if err != nil || fr.StatusCode != 200 {
			http.Error(w, "download failed: "+f.Path, 502)
			return
		}
		os.MkdirAll(filepath.Dir(dst), 0755)
		mode := os.FileMode(0644)
		if f.Mode != 0 {
			mode = os.FileMode(f.Mode)
		}
		tmp := dst + ".new"
		if err := os.WriteFile(tmp, data, mode); err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		os.Rename(tmp, dst)
		changed = append(changed, f.Path)
	}
	json.NewEncoder(w).Encode(map[string]any{"changed": changed})
}

// handleKV stores small JSON documents for the frontend (offline lists, settings).
func handleKV(w http.ResponseWriter, r *http.Request) {
	cors(w)
	key := strings.TrimPrefix(r.URL.Path, "/kv/")
	if key == "" || strings.ContainsAny(key, "/\\.") {
		http.Error(w, "bad key", 400)
		return
	}
	dir := filepath.Join(filepath.Dir(configPath), "kv")
	os.MkdirAll(dir, 0755)
	p := filepath.Join(dir, key+".json")
	switch r.Method {
	case "POST", "PUT":
		b, _ := io.ReadAll(io.LimitReader(r.Body, 20<<20))
		tmp := p + ".tmp"
		if err := os.WriteFile(tmp, b, 0644); err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		os.Rename(tmp, p)
		w.Write([]byte(`{"ok":true}`))
	default:
		b, err := os.ReadFile(p)
		if err != nil {
			w.Write([]byte("null"))
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write(b)
	}
}

// handleUI serves the QML files under /ui/<version>/<file>. Each reload of the
// interface uses a new <version>, so the QML engine of xochitl (which caches
// components by URL for its whole life) always loads the files on disk.
// A remote directory cannot be listed, so the qmldir is generated here.
func handleUI(w http.ResponseWriter, r *http.Request) {
	parts := strings.SplitN(strings.TrimPrefix(r.URL.Path, "/ui/"), "/", 2)
	if len(parts) < 2 || parts[1] == "" || strings.Contains(parts[1], "..") {
		http.NotFound(w, r)
		return
	}
	exe, _ := os.Executable()
	dir := filepath.Join(filepath.Dir(filepath.Dir(exe)), "ui")
	w.Header().Set("Cache-Control", "no-store")
	if parts[1] == "qmldir" {
		files, _ := filepath.Glob(filepath.Join(dir, "*.qml"))
		var b strings.Builder
		for _, f := range files {
			n := filepath.Base(f)
			if n[0] >= 'A' && n[0] <= 'Z' {
				fmt.Fprintf(&b, "%s 1.0 %s\n", strings.TrimSuffix(n, ".qml"), n)
			}
		}
		w.Write([]byte(b.String()))
		return
	}
	http.ServeFile(w, r, filepath.Join(dir, filepath.FromSlash(parts[1])))
}

func httpLoop() {
	mux := http.NewServeMux()
	mux.HandleFunc("/kv/", handleKV)
	mux.HandleFunc("/blob/", handleBlob)
	mux.HandleFunc("/prefetch", handlePrefetch)
	mux.HandleFunc("/status", handleStatus)
	mux.HandleFunc("/cache/clear", handleClearCache)
	mux.HandleFunc("/exec", handleExec)
	mux.HandleFunc("/update", handleUpdate)
	mux.HandleFunc("/ui/", handleUI)
	srv := &http.Server{Addr: httpAddr, Handler: mux}
	if err := srv.ListenAndServe(); err != nil {
		log.Printf("http: %v", err)
	}
}

// ---------------------------------------------------------------- appload

// apploadLoop keeps the AppLoad socket open and exits when AppLoad asks.
func apploadLoop(sockPath string) {
	fd, err := syscall.Socket(syscall.AF_UNIX, syscall.SOCK_SEQPACKET, 0)
	if err != nil {
		log.Printf("appload socket: %v", err)
		return
	}
	if err := syscall.Connect(fd, &syscall.SockaddrUnix{Name: sockPath}); err != nil {
		log.Printf("appload connect: %v", err)
		return
	}
	buf := make([]byte, 64*1024)
	for {
		n, err := syscall.Read(fd, buf[:8])
		if err != nil || n < 8 {
			log.Printf("appload socket closed")
			tabletWifi.stop()
			os.Exit(0)
		}
		typ := int32(uint32(buf[0]) | uint32(buf[1])<<8 | uint32(buf[2])<<16 | uint32(buf[3])<<24)
		length := int(uint32(buf[4]) | uint32(buf[5])<<8 | uint32(buf[6])<<16 | uint32(buf[7])<<24)
		if length > 0 {
			body := make([]byte, length)
			syscall.Read(fd, body)
		}
		if typ == -1 { // MESSAGE_SYSTEM_TERMINATE
			tabletWifi.stop()
			os.Exit(0)
		}
	}
}

func main() {
	if v := os.Getenv("PAPERDESK_CONFIG"); v != "" {
		configPath = v
	}
	if v := os.Getenv("PAPERDESK_CACHE"); v != "" {
		cacheDir = v
	}
	os.MkdirAll(filepath.Dir(configPath), 0755)
	os.MkdirAll(cacheDir, 0755)
	logf, err := os.OpenFile("/tmp/paperdesk-backend.log", os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0644)
	if err == nil {
		log.SetOutput(logf)
	}
	log.Printf("start %v", os.Args)
	loadConfig()
	go relayLoop()
	go wifiLoop()
	go httpLoop()
	if len(os.Args) > 1 {
		go apploadLoop(os.Args[1])
	}
	select {}
}
