// The tablet's Wi-Fi, looked after only while the interface is open.
//
//   - When a phone hotspot drops everyone for a moment, the Wi-Fi driver of the
//     tablet often loses the link without telling: NetworkManager keeps saying
//     "connected" and never tries again, for hours. Asking it to connect again
//     repairs that. If the hotspot is not back yet, NetworkManager soon gives
//     up too, so keep asking.
//   - The Wi-Fi power saving adds about 100 ms to every exchange. It is off
//     while the interface is open, and put back after.
//
// Wi-Fi switched off by the user is left alone, and so is a Wi-Fi that never
// worked since the interface was opened.
package main

import (
	"context"
	"log"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"time"
)

type wifi struct {
	carrier func() string // "1", "0", or "" (no Wi-Fi, or switched off)
	run     func(limit time.Duration, name string, args ...string) (string, error)

	mu       sync.Mutex
	saving   bool // power saving was on, to put back
	awake    bool // we switched it off
	downFor  int  // checks in a row without a radio link
	had      bool // the Wi-Fi worked since the interface was opened
	repaired time.Time
	checked  time.Time
}

const (
	wifiDev   = "wlan0"
	retryWifi = 10 * time.Second
)

var tabletWifi = &wifi{
	carrier: func() string {
		b, err := os.ReadFile("/sys/class/net/" + wifiDev + "/carrier")
		if err != nil {
			return ""
		}
		return strings.TrimSpace(string(b))
	},
	run: func(limit time.Duration, name string, args ...string) (string, error) {
		ctx, cancel := context.WithTimeout(context.Background(), limit)
		defer cancel()
		b, err := exec.CommandContext(ctx, name, args...).CombinedOutput()
		return string(b), err
	},
}

// check runs every few seconds; open: an interface is connected to the relay.
// It says whether the Wi-Fi has just been repaired.
func (w *wifi) check(open bool) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !open {
		w.restore()
		w.downFor, w.had = 0, false
		return false
	}
	switch w.carrier() {
	case "1":
		w.downFor, w.had = 0, true
		// a new connection can switch it on again: look from time to time
		if time.Since(w.checked) > 30*time.Second {
			w.checked = time.Now()
			w.stayAwake()
		}
	case "0":
		w.downFor++
		if w.downFor < 2 || time.Since(w.repaired) < retryWifi {
			return false
		}
		s, err := w.run(5*time.Second, "nmcli", "-g", "GENERAL.STATE", "device", "show", wifiDev)
		s = strings.TrimSpace(s)
		stuck := strings.HasPrefix(s, "100")
		gaveUp := w.had && strings.HasPrefix(s, "30") // 20: switched off; 40 to 90: busy connecting
		if err != nil || !stuck && !gaveUp {
			return false
		}
		id := w.lastNetwork()
		if id == "" {
			return false
		}
		w.repaired, w.had = time.Now(), true
		log.Printf("wifi: no radio link (state %s), connecting again", s)
		if gaveUp { // it may not know that the network is back
			w.run(8*time.Second, "nmcli", "device", "wifi", "list", "--rescan", "yes")
		}
		_, err = w.run(30*time.Second, "nmcli", "-w", "25", "connection", "up", id)
		w.repaired = time.Now()
		if err != nil {
			log.Printf("wifi: not back yet (%v)", err)
			return false
		}
		log.Printf("wifi: back")
		w.downFor, w.checked = 0, time.Time{}
		return true
	}
	return false
}

// lastNetwork is the saved Wi-Fi used most recently.
func (w *wifi) lastNetwork() string {
	s, _ := w.run(5*time.Second, "nmcli", "-t", "-f", "TIMESTAMP,UUID,TYPE", "connection", "show")
	best, id := int64(-1), ""
	for _, l := range strings.Split(s, "\n") {
		f := strings.Split(strings.TrimSpace(l), ":")
		if len(f) != 3 || !strings.Contains(f[2], "wireless") {
			continue
		}
		if t, _ := strconv.ParseInt(f[0], 10, 64); t > best {
			best, id = t, f[1]
		}
	}
	return id
}

func (w *wifi) stayAwake() {
	s, err := w.run(3*time.Second, "iw", "dev", wifiDev, "get", "power_save")
	if err != nil || !strings.Contains(s, "on") {
		return
	}
	w.saving = true
	if _, err := w.run(3*time.Second, "iw", "dev", wifiDev, "set", "power_save", "off"); err == nil {
		w.awake = true
	}
}

// restore puts the power saving back as it was. The caller holds mu.
func (w *wifi) restore() {
	if w.awake && w.saving {
		w.run(3*time.Second, "iw", "dev", wifiDev, "set", "power_save", "on")
	}
	w.awake, w.checked = false, time.Time{}
}

func (w *wifi) stop() {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.restore()
}

func wifiLoop() {
	for range time.Tick(2 * time.Second) {
		open := false
		fronts.Range(func(_, _ any) bool { open = true; return false })
		if tabletWifi.check(open) {
			fronts.Range(func(k, _ any) bool {
				select {
				case k.(*front).retry <- struct{}{}:
				default:
				}
				return true
			})
		}
	}
}
