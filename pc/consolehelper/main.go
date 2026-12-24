// consolehelper: lets Paper Desk see and type into terminals that were opened
// directly on the PC (Windows Terminal tabs, classic consoles, VS Code), e.g. a
// Claude Code session started before leaving.
//
// It attaches to the console of the target process (AttachConsole), reads the
// screen buffer with its colours (ReadConsoleOutputW) and writes keystrokes into
// the console input buffer (WriteConsoleInputW). No window focus is needed, so
// it works with the screens off.
//
// Protocol: one JSON request per line on stdin, one JSON reply per line on stdout.
//   {"op":"list","exclude":[pid,...]}
//   {"op":"read","pid":N,"history":false}
//   {"op":"wthistory","pid":N}
//   {"op":"input","pid":N,"text":"..."}
//   {"op":"key","pid":N,"key":"up","mods":{"ctrl":false,"alt":false,"shift":false}}
package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"syscall"
	"unicode/utf16"
	"unsafe"
)

var (
	k32                            = syscall.NewLazyDLL("kernel32.dll")
	u32                            = syscall.NewLazyDLL("user32.dll")
	pFreeConsole                   = k32.NewProc("FreeConsole")
	pAttachConsole                 = k32.NewProc("AttachConsole")
	pGetConsoleWindow              = k32.NewProc("GetConsoleWindow")
	pGetConsoleTitleW              = k32.NewProc("GetConsoleTitleW")
	pGetConsoleProcessList         = k32.NewProc("GetConsoleProcessList")
	pGetConsoleScreenBufferInfoEx  = k32.NewProc("GetConsoleScreenBufferInfoEx")
	pReadConsoleOutputW            = k32.NewProc("ReadConsoleOutputW")
	pWriteConsoleInputW            = k32.NewProc("WriteConsoleInputW")
	pGetConsoleCursorInfo          = k32.NewProc("GetConsoleCursorInfo")
	pSetConsoleCtrlHandler         = k32.NewProc("SetConsoleCtrlHandler")
	pIsWindowVisible               = u32.NewProc("IsWindowVisible")
	pVkKeyScanW                    = u32.NewProc("VkKeyScanW")
	pMapVirtualKeyW                = u32.NewProc("MapVirtualKeyW")
)

type coord struct{ X, Y int16 }
type smallRect struct{ Left, Top, Right, Bottom int16 }
type csbiEx struct {
	CbSize               uint32
	DwSize               coord
	DwCursorPosition     coord
	WAttributes          uint16
	SrWindow             smallRect
	DwMaximumWindowSize  coord
	WPopupAttributes     uint16
	BFullscreenSupported int32
	ColorTable           [16]uint32
}
type charInfo struct{ Char, Attr uint16 }
type keyRecord struct {
	EventType       uint16
	_               uint16
	KeyDown         int32
	RepeatCount     uint16
	VirtualKeyCode  uint16
	VirtualScanCode uint16
	UnicodeChar     uint16
	ControlKeyState uint32
}

func packCoord(c coord) uintptr { return uintptr(uint16(c.X)) | uintptr(uint16(c.Y))<<16 }

// ------------------------------------------------------------ attach

func attach(pid int) error {
	pFreeConsole.Call()
	r, _, err := pAttachConsole.Call(uintptr(pid))
	if r == 0 {
		return fmt.Errorf("console introuvable (%v)", err)
	}
	return nil
}

func detach() { pFreeConsole.Call() }

func openCon(name string) (syscall.Handle, error) {
	p, _ := syscall.UTF16PtrFromString(name)
	return syscall.CreateFile(p, syscall.GENERIC_READ|syscall.GENERIC_WRITE,
		syscall.FILE_SHARE_READ|syscall.FILE_SHARE_WRITE, nil, syscall.OPEN_EXISTING, 0, 0)
}

func consoleTitle() string {
	buf := make([]uint16, 1024)
	n, _, _ := pGetConsoleTitleW.Call(uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	return syscall.UTF16ToString(buf[:n])
}

func consolePids() []int {
	buf := make([]uint32, 256)
	n, _, _ := pGetConsoleProcessList.Call(uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	out := make([]int, 0, n)
	for i := 0; i < int(n) && i < len(buf); i++ {
		if int(buf[i]) != os.Getpid() {
			out = append(out, int(buf[i]))
		}
	}
	return out
}

// ------------------------------------------------------------ processes

type proc struct {
	pid, ppid int
	name      string
}

func processes() map[int]proc {
	out := map[int]proc{}
	snap, err := syscall.CreateToolhelp32Snapshot(syscall.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return out
	}
	defer syscall.CloseHandle(snap)
	var e syscall.ProcessEntry32
	e.Size = uint32(unsafe.Sizeof(e))
	for err = syscall.Process32First(snap, &e); err == nil; err = syscall.Process32Next(snap, &e) {
		out[int(e.ProcessID)] = proc{int(e.ProcessID), int(e.ParentProcessID), syscall.UTF16ToString(e.ExeFile[:])}
	}
	return out
}

var consoleish = map[string]bool{
	"powershell.exe": true, "pwsh.exe": true, "cmd.exe": true, "node.exe": true, "claude.exe": true,
	"codex.exe": true, "opencode.exe": true, "bash.exe": true, "wsl.exe": true, "python.exe": true,
	"py.exe": true, "bun.exe": true, "ssh.exe": true, "ollama.exe": true, "nu.exe": true, "deno.exe": true,
}

type consoleInfo struct {
	Pid   int      `json:"pid"`
	Title string   `json:"title"`
	Host  string   `json:"host"`
	Procs []string `json:"procs"`
	Cols  int      `json:"cols"`
	Rows  int      `json:"rows"`
}

func list(exclude []int) []consoleInfo {
	ps := processes()
	// everything below an excluded pid (Paper Desk's own terminals) is skipped
	excl := map[int]bool{}
	for _, p := range exclude {
		excl[p] = true
	}
	under := func(pid int) bool {
		for i := 0; i < 64 && pid > 4; i++ {
			if excl[pid] {
				return true
			}
			p, ok := ps[pid]
			if !ok {
				return false
			}
			pid = p.ppid
		}
		return false
	}
	// A real terminal tab: the console's first process was started by the
	// terminal itself. Consoles started by a program (MCP servers, tools…) are skipped.
	hostOf := func(root int) string {
		p, ok := ps[root]
		if !ok {
			return ""
		}
		switch strings.ToLower(ps[p.ppid].name) {
		case "windowsterminal.exe", "openconsole.exe":
			return "wt"
		case "code.exe":
			return "vscode"
		case "explorer.exe", "conhost.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "":
			return "console"
		}
		return ""
	}
	seen := map[int]bool{}
	var out []consoleInfo
	for _, p := range ps {
		if seen[p.pid] || !consoleish[strings.ToLower(p.name)] || under(p.pid) || p.pid == os.Getpid() {
			continue
		}
		if attach(p.pid) != nil {
			continue
		}
		pids := consolePids()
		hwnd, _, _ := pGetConsoleWindow.Call()
		visible := false
		if hwnd != 0 {
			v, _, _ := pIsWindowVisible.Call(hwnd)
			visible = v != 0
		}
		title := consoleTitle()
		cols, rows := 0, 0
		if h, err := openCon("CONOUT$"); err == nil {
			var info csbiEx
			info.CbSize = uint32(unsafe.Sizeof(info))
			if r, _, _ := pGetConsoleScreenBufferInfoEx.Call(uintptr(h), uintptr(unsafe.Pointer(&info))); r != 0 {
				cols = int(info.SrWindow.Right-info.SrWindow.Left) + 1
				rows = int(info.SrWindow.Bottom-info.SrWindow.Top) + 1
			}
			syscall.CloseHandle(h)
		}
		detach()
		in := map[int]bool{}
		for _, q := range pids {
			seen[q] = true
			in[q] = true
		}
		// root = the process of this console whose parent is not in it
		root := p.pid
		for _, q := range pids {
			if qp, ok := ps[q]; ok && !in[qp.ppid] && consoleish[strings.ToLower(qp.name)] {
				root = q
				break
			}
		}
		host := hostOf(root)
		if host == "" || (host == "console" && !visible) {
			continue // console of a background tool, not a terminal tab
		}
		names := []string{}
		for _, q := range pids {
			if qp, ok := ps[q]; ok && qp.name != "conhost.exe" && qp.name != "OpenConsole.exe" {
				names = append(names, qp.name)
			}
		}
		out = append(out, consoleInfo{root, title, host, names, cols, rows})
	}
	return out
}

// ------------------------------------------------------------ read

type screen struct {
	Cols  int     `json:"cols"`
	Rows  int     `json:"rows"`
	Title string  `json:"title"`
	Cur   [3]int  `json:"cur"`
	Lines [][]any `json:"lines"`
}

func hex(c uint32) string { // COLORREF is 0x00BBGGRR
	return fmt.Sprintf("#%02x%02x%02x", c&0xff, (c>>8)&0xff, (c>>16)&0xff)
}

func read(pid int, history bool) (*screen, error) {
	if err := attach(pid); err != nil {
		return nil, err
	}
	defer detach()
	h, err := openCon("CONOUT$")
	if err != nil {
		return nil, err
	}
	defer syscall.CloseHandle(h)
	var info csbiEx
	info.CbSize = uint32(unsafe.Sizeof(info))
	if r, _, e := pGetConsoleScreenBufferInfoEx.Call(uintptr(h), uintptr(unsafe.Pointer(&info))); r == 0 {
		return nil, e
	}
	win := info.SrWindow
	if history {
		win.Top = 0
		win.Bottom = info.SrWindow.Bottom
	}
	cols := int(win.Right-win.Left) + 1
	rows := int(win.Bottom-win.Top) + 1
	s := &screen{Cols: cols, Rows: rows, Title: consoleTitle()}
	defFg, defBg := info.WAttributes&0xf, (info.WAttributes>>4)&0xf
	// Reading big regions at once can fail: go in bands of rows.
	for top := int(win.Top); top <= int(win.Bottom); {
		band := 40
		if top+band-1 > int(win.Bottom) {
			band = int(win.Bottom) - top + 1
		}
		buf := make([]charInfo, cols*band)
		reg := smallRect{win.Left, int16(top), win.Right, int16(top + band - 1)}
		r, _, e := pReadConsoleOutputW.Call(uintptr(h), uintptr(unsafe.Pointer(&buf[0])),
			packCoord(coord{int16(cols), int16(band)}), 0, uintptr(unsafe.Pointer(&reg)))
		if r == 0 {
			return nil, e
		}
		for y := 0; y < band; y++ {
			s.Lines = append(s.Lines, rowRuns(buf[y*cols:(y+1)*cols], &info, defFg, defBg))
		}
		top += band
	}
	ci := struct {
		Size    uint32
		Visible int32
	}{}
	pGetConsoleCursorInfo.Call(uintptr(h), uintptr(unsafe.Pointer(&ci)))
	vis := 0
	if ci.Visible != 0 {
		vis = 1
	}
	s.Cur = [3]int{int(info.DwCursorPosition.X - win.Left), int(info.DwCursorPosition.Y - win.Top), vis}
	return s, nil
}

// Same run format as Paper Desk's own terminals: [col, text, fg, bg, flags].
func rowRuns(cells []charInfo, info *csbiEx, defFg, defBg uint16) []any {
	var runs []any
	var cur []any
	var text []uint16
	flush := func() {
		if cur != nil {
			cur[1] = string(utf16.Decode(text))
			runs = append(runs, cur)
		}
	}
	for x, c := range cells {
		if c.Attr&0x200 != 0 { // trailing half of a wide character
			continue
		}
		fgI, bgI := c.Attr&0xf, (c.Attr>>4)&0xf
		fg, bg := "", ""
		if fgI != defFg {
			fg = hex(info.ColorTable[fgI])
		}
		if bgI != defBg {
			bg = hex(info.ColorTable[bgI])
		}
		flags := 0
		if c.Attr&0x4000 != 0 {
			flags |= 8
		}
		if c.Attr&0x8000 != 0 {
			flags |= 4
		}
		if c.Attr&0x100 != 0 {
			flags |= 64
		}
		ch := c.Char
		if ch == 0 {
			ch = ' '
		}
		if cur != nil && cur[2] == fg && cur[3] == bg && cur[4] == flags && flags&64 == 0 {
			text = append(text, ch)
			continue
		}
		flush()
		cur = []any{x, "", fg, bg, flags}
		text = []uint16{ch}
	}
	flush()
	// drop trailing blanks with the default background
	for len(runs) > 0 {
		r := runs[len(runs)-1].([]any)
		if r[3] == "" && r[4].(int)&8 == 0 {
			t := strings.TrimRight(r[1].(string), " ")
			if t == "" {
				runs = runs[:len(runs)-1]
				continue
			}
			r[1] = t
		}
		break
	}
	if runs == nil {
		runs = []any{}
	}
	return runs
}

// ------------------------------------------------------------ input

const (
	shiftPressed = 0x10
	ctrlPressed  = 0x08
	altPressed   = 0x02
	enhancedKey  = 0x100
)

func rec(vk uint16, ch uint16, state uint32, down bool) keyRecord {
	sc, _, _ := pMapVirtualKeyW.Call(uintptr(vk), 0)
	d := int32(0)
	if down {
		d = 1
	}
	return keyRecord{EventType: 1, KeyDown: d, RepeatCount: 1, VirtualKeyCode: vk, VirtualScanCode: uint16(sc), UnicodeChar: ch, ControlKeyState: state}
}

func press(vk, ch uint16, state uint32) []keyRecord {
	return []keyRecord{rec(vk, ch, state, true), rec(vk, ch, state, false)}
}

func textRecords(text string) []keyRecord {
	var out []keyRecord
	for _, u := range utf16.Encode([]rune(text)) {
		switch {
		case u == '\r' || u == '\n':
			out = append(out, press(0x0D, 13, 0)...)
		case u == '\t':
			out = append(out, press(0x09, 9, 0)...)
		case u == 0x1b:
			out = append(out, press(0x1B, 27, 0)...)
		case u == 0x7f || u == 8:
			out = append(out, press(0x08, 8, 0)...)
		case u >= 1 && u <= 26:
			out = append(out, press(uint16('A'+u-1), u, ctrlPressed)...)
		case u >= 0xD800 && u <= 0xDFFF:
			out = append(out, press(0, u, 0)...)
		default:
			r, _, _ := pVkKeyScanW.Call(uintptr(u))
			vk, state := uint16(0), uint32(0)
			if int16(r) != -1 {
				vk = uint16(r & 0xff)
				if r&0x100 != 0 {
					state |= shiftPressed
				}
				// AltGr characters (e.g. @ # { on AZERTY): send the character only
				if r&0x600 != 0 {
					vk, state = 0, 0
				}
			}
			out = append(out, press(vk, u, state)...)
		}
	}
	return out
}

var namedKeys = map[string]struct {
	vk  uint16
	ch  uint16
	ext bool
}{
	"up": {0x26, 0, true}, "down": {0x28, 0, true}, "left": {0x25, 0, true}, "right": {0x27, 0, true},
	"home": {0x24, 0, true}, "end": {0x23, 0, true}, "pageup": {0x21, 0, true}, "pagedown": {0x22, 0, true},
	"insert": {0x2D, 0, true}, "delete": {0x2E, 0, true}, "enter": {0x0D, 13, false}, "tab": {0x09, 9, false},
	"backspace": {0x08, 8, false}, "escape": {0x1B, 27, false}, "space": {0x20, ' ', false},
	"f1": {0x70, 0, false}, "f2": {0x71, 0, false}, "f3": {0x72, 0, false}, "f4": {0x73, 0, false},
	"f5": {0x74, 0, false}, "f6": {0x75, 0, false}, "f7": {0x76, 0, false}, "f8": {0x77, 0, false},
	"f9": {0x78, 0, false}, "f10": {0x79, 0, false}, "f11": {0x7A, 0, false}, "f12": {0x7B, 0, false},
}

type mods struct{ Ctrl, Alt, Shift bool }

func keyRecords(key string, m mods) []keyRecord {
	state := uint32(0)
	if m.Ctrl {
		state |= ctrlPressed
	}
	if m.Alt {
		state |= altPressed
	}
	if m.Shift {
		state |= shiftPressed
	}
	if k, ok := namedKeys[key]; ok {
		if k.ext {
			state |= enhancedKey
		}
		ch := k.ch
		if m.Ctrl && key == "space" {
			ch = 0
		}
		return press(k.vk, ch, state)
	}
	if len(key) == 1 {
		c := strings.ToUpper(key)[0]
		if m.Ctrl && c >= 'A' && c <= 'Z' {
			return press(uint16(c), uint16(c-'A'+1), state)
		}
		return textRecords(key)
	}
	return nil
}

func write(pid int, recs []keyRecord) error {
	if len(recs) == 0 {
		return nil
	}
	if err := attach(pid); err != nil {
		return err
	}
	defer detach()
	h, err := openCon("CONIN$")
	if err != nil {
		return err
	}
	defer syscall.CloseHandle(h)
	var n uint32
	r, _, e := pWriteConsoleInputW.Call(uintptr(h), uintptr(unsafe.Pointer(&recs[0])), uintptr(len(recs)), uintptr(unsafe.Pointer(&n)))
	if r == 0 {
		return e
	}
	return nil
}

// ------------------------------------------------------------ main loop

type request struct {
	Op      string `json:"op"`
	Pid     int    `json:"pid"`
	Text    string `json:"text"`
	Key     string `json:"key"`
	Mods    mods   `json:"mods"`
	History bool   `json:"history"`
	Exclude []int  `json:"exclude"`
	ID      any    `json:"id"`
}

func main() {
	pFreeConsole.Call()
	pSetConsoleCtrlHandler.Call(0, 1) // never die from a Ctrl+C sent to an attached console
	go docsThread()
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<24)
	out := json.NewEncoder(os.Stdout)
	for in.Scan() {
		var q request
		reply := map[string]any{}
		if err := json.Unmarshal(in.Bytes(), &q); err != nil {
			reply["error"] = err.Error()
			out.Encode(reply)
			continue
		}
		reply["id"] = q.ID
		var data any
		var err error
		switch q.Op {
		case "list":
			data = list(q.Exclude)
		case "clipseq":
			data = clipSeq()
		case "clip":
			data = clipRead()
		case "read":
			data, err = read(q.Pid, q.History)
		case "wthistory":
			data, err = readWtHistory(q.Pid)
		case "input":
			err = write(q.Pid, textRecords(q.Text))
			data = true
		case "key":
			err = write(q.Pid, keyRecords(q.Key, q.Mods))
			data = true
		default:
			err = fmt.Errorf("op inconnue: %s", q.Op)
		}
		if err != nil {
			reply["error"] = err.Error()
		} else {
			reply["data"] = data
		}
		out.Encode(reply)
	}
}
