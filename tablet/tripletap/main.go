// paperdesk-tripletap: press the power button 3 times (within ~2 s each) to
// (re)start xovi, which brings back AppLoad and Paper Desk after a reboot.
// Same idea as xovi-tripletap, without the third-party evtest binary.
package main

import (
	"encoding/binary"
	"log"
	"os"
	"os/exec"
	"time"
)

const (
	device   = "/dev/input/event0" // snvs-powerkey
	evKey    = 1
	keyPower = 116
	presses  = 3
	window   = 2 * time.Second
)

func main() {
	f, err := os.Open(device)
	if err != nil {
		log.Fatal(err)
	}
	buf := make([]byte, 24) // struct input_event on aarch64
	count, last := 0, time.Time{}
	for {
		if _, err := f.Read(buf); err != nil {
			log.Fatal(err)
		}
		typ := binary.LittleEndian.Uint16(buf[16:])
		code := binary.LittleEndian.Uint16(buf[18:])
		val := int32(binary.LittleEndian.Uint32(buf[20:]))
		if typ != evKey || code != keyPower || val != 1 {
			continue
		}
		now := time.Now()
		if now.Sub(last) <= window {
			count++
		} else {
			count = 1
		}
		last = now
		if count >= presses {
			count = 0
			log.Print("triple press: starting xovi")
			time.Sleep(1500 * time.Millisecond) // let the screen settle after wake
			out, err := exec.Command("/home/root/xovi/start").CombinedOutput()
			log.Printf("xovi start: %v %s", err, out)
		}
	}
}
