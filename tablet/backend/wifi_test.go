package main

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func TestWifi(t *testing.T) {
	carrier, state, save, inRange := "1", "100 (connected)", "on", true
	var did []string
	w := &wifi{carrier: func() string { return carrier }, run: func(_ time.Duration, name string, a ...string) (string, error) {
		s := name + " " + strings.Join(a, " ")
		switch {
		case strings.Contains(s, "get power_save"):
			return "Power save: " + save, nil
		case strings.Contains(s, "set power_save"):
			save = a[len(a)-1]
		case strings.Contains(s, "GENERAL.STATE"):
			return state + "\n", nil
		case strings.Contains(s, "TIMESTAMP"):
			return "5:old:802-11-wireless\n9:new:802-11-wireless\n99:usb:802-3-ethernet\n", nil
		case strings.Contains(s, "connection up"):
			did = append(did, a[len(a)-1])
			if !inRange {
				state = "30 (disconnected)"
				return "", errors.New("not found")
			}
		}
		return "", nil
	}}
	w.check(false)
	if save != "on" {
		t.Fatal("touched the power saving while closed")
	}
	w.check(true)
	if save != "off" {
		t.Fatal("power saving still on")
	}
	// switched off, or busy connecting: left alone
	carrier = "0"
	for _, state = range []string{"20 (unavailable)", "50 (connecting)"} {
		for i := 0; i < 6; i++ {
			w.check(true)
		}
	}
	if len(did) != 0 {
		t.Fatal("touched a Wi-Fi that was switched off or connecting")
	}
	// lost without a word, and the hotspot is not back yet: tried again, not in a tight loop
	state, inRange = "100 (connected)", false
	for i := 0; i < 9; i++ {
		w.check(true)
	}
	if len(did) != 1 || did[0] != "new" {
		t.Fatalf("first try: %v", did)
	}
	inRange, w.repaired = true, time.Time{}
	if !w.check(true) || len(did) != 2 {
		t.Fatalf("second try: %v", did)
	}
	// never worked since the interface was opened: left alone
	w.check(false)
	state, w.repaired = "30 (disconnected)", time.Time{}
	for i := 0; i < 6; i++ {
		w.check(true)
	}
	if len(did) != 2 {
		t.Fatal("reconnected a Wi-Fi the user may have left")
	}
	w.check(false)
	if save != "on" {
		t.Fatal("power saving not put back")
	}
}
