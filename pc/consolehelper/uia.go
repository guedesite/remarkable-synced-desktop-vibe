package main

// History of Windows Terminal tabs. A console attached to such a tab only holds
// its screen: the rows above belong to Windows Terminal, which gives them to
// screen readers (UI Automation). Read there, without focus or keystrokes, the
// text comes without its colours. Only the tab shown by each window (all its
// panes) can be read.

import (
	"fmt"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	ole32               = syscall.NewLazyDLL("ole32.dll")
	oleaut              = syscall.NewLazyDLL("oleaut32.dll")
	pCoInitializeEx     = ole32.NewProc("CoInitializeEx")
	pCoCreateInstance   = ole32.NewProc("CoCreateInstance")
	pSysAllocString     = oleaut.NewProc("SysAllocString")
	pSysFreeString      = oleaut.NewProc("SysFreeString")
	pSysStringLen       = oleaut.NewProc("SysStringLen")
	pEnumWindows        = u32.NewProc("EnumWindows")
	pGetClassNameW      = u32.NewProc("GetClassNameW")
	clsidCUIAutomation  = syscall.GUID{Data1: 0xff48dba4, Data2: 0x60ef, Data3: 0x4201, Data4: [8]byte{0xaa, 0x87, 0x54, 0x10, 0x3e, 0xef, 0x59, 0x4e}}
	iidIUIAutomation    = syscall.GUID{Data1: 0x30cbe57d, Data2: 0xd9d0, Data3: 0x452a, Data4: [8]byte{0xab, 0x13, 0x7a, 0xc5, 0xac, 0x48, 0x25, 0xee}}
	iidTextPattern      = syscall.GUID{Data1: 0x32eba289, Data2: 0x3583, Data3: 0x42c9, Data4: [8]byte{0x9c, 0x59, 0x3b, 0x6d, 0x9a, 0x1e, 0x9b, 0x6a}}
	foundWindows        []uintptr
	enumWindowsCallback = syscall.NewCallback(func(h, _ uintptr) uintptr {
		var b [64]uint16
		pGetClassNameW.Call(h, uintptr(unsafe.Pointer(&b[0])), 64)
		if syscall.UTF16ToString(b[:]) == "CASCADIA_HOSTING_WINDOW_CLASS" {
			foundWindows = append(foundWindows, h)
		}
		return 1
	})
)

// Places in the COM tables (UIAutomationClient.h).
const (
	vRelease                 = 2
	vAutoElementFromHandle   = 6
	vAutoCreatePropCondition = 23
	vElemFindAll             = 6
	vElemGetPatternAs        = 14
	vArrLength               = 3
	vArrGet                  = 4
	vTextDocumentRange       = 7
	vRangeGetText            = 12
	propClassName            = 30012
	patternText              = 10014
	scopeDescendants         = 4
)

type comObj struct{ vtbl *[64]uintptr }

func (o *comObj) call(i int, args ...uintptr) error {
	r, _, _ := syscall.SyscallN(o.vtbl[i], append([]uintptr{uintptr(unsafe.Pointer(o))}, args...)...)
	if int32(r) < 0 {
		return fmt.Errorf("accessibilité : erreur %#x", uint32(r))
	}
	return nil
}
func (o *comObj) release() {
	if o != nil {
		o.call(vRelease)
	}
}

type variant struct {
	VT  uint16
	_   [3]uint16
	Val uintptr
	_   uintptr
}

// ------------------------------------------------------------ one thread for it
// A frozen window must not block the reading of the other terminals.
type docsReply struct {
	docs []string
	err  error
}

var docsAsk = make(chan chan docsReply)

func docsThread() {
	runtime.LockOSThread()
	pCoInitializeEx.Call(0, 0)
	var auto, cond *comObj
	for c := range docsAsk {
		if auto == nil {
			pCoCreateInstance.Call(uintptr(unsafe.Pointer(&clsidCUIAutomation)), 0, 1, uintptr(unsafe.Pointer(&iidIUIAutomation)), uintptr(unsafe.Pointer(&auto)))
			if auto == nil {
				c <- docsReply{nil, fmt.Errorf("accessibilité indisponible")}
				continue
			}
			name, _ := syscall.UTF16PtrFromString("TermControl")
			bstr, _, _ := pSysAllocString.Call(uintptr(unsafe.Pointer(name)))
			v := variant{VT: 8, Val: bstr}
			if err := auto.call(vAutoCreatePropCondition, propClassName, uintptr(unsafe.Pointer(&v)), uintptr(unsafe.Pointer(&cond))); err != nil {
				auto.release()
				auto = nil
				c <- docsReply{nil, err}
				continue
			}
		}
		foundWindows = nil
		pEnumWindows.Call(enumWindowsCallback, 0)
		var out []string
		for _, h := range foundWindows {
			out = append(out, windowDocs(auto, cond, h)...)
		}
		c <- docsReply{out, nil}
	}
}

func windowDocs(auto, cond *comObj, hwnd uintptr) (out []string) {
	var win, all *comObj
	if auto.call(vAutoElementFromHandle, hwnd, uintptr(unsafe.Pointer(&win))) != nil || win == nil {
		return
	}
	defer win.release()
	if win.call(vElemFindAll, scopeDescendants, uintptr(unsafe.Pointer(cond)), uintptr(unsafe.Pointer(&all))) != nil || all == nil {
		return
	}
	defer all.release()
	var n int32
	all.call(vArrLength, uintptr(unsafe.Pointer(&n)))
	for i := int32(0); i < n; i++ {
		if t, ok := controlText(all, i); ok {
			out = append(out, t)
		}
	}
	return
}

func controlText(all *comObj, i int32) (string, bool) {
	var el, tp, rng *comObj
	if all.call(vArrGet, uintptr(i), uintptr(unsafe.Pointer(&el))) != nil || el == nil {
		return "", false
	}
	defer el.release()
	if el.call(vElemGetPatternAs, patternText, uintptr(unsafe.Pointer(&iidTextPattern)), uintptr(unsafe.Pointer(&tp))) != nil || tp == nil {
		return "", false
	}
	defer tp.release()
	if tp.call(vTextDocumentRange, uintptr(unsafe.Pointer(&rng))) != nil || rng == nil {
		return "", false
	}
	defer rng.release()
	var bstr *uint16
	if rng.call(vRangeGetText, ^uintptr(0), uintptr(unsafe.Pointer(&bstr))) != nil || bstr == nil {
		return "", false
	}
	defer pSysFreeString.Call(uintptr(unsafe.Pointer(bstr)))
	n, _, _ := pSysStringLen.Call(uintptr(unsafe.Pointer(bstr)))
	return syscall.UTF16ToString(unsafe.Slice(bstr, n)), true
}

var docsLate chan docsReply // an answer that did not come in time

func terminalDocs() ([]string, error) {
	if docsLate != nil {
		select {
		case <-docsLate:
			docsLate = nil
		default:
			return nil, fmt.Errorf("Windows Terminal ne répond pas")
		}
	}
	c := make(chan docsReply, 1)
	docsAsk <- c
	select {
	case r := <-c:
		return r.docs, r.err
	case <-time.After(3 * time.Second):
		docsLate = c
		return nil, fmt.Errorf("Windows Terminal ne répond pas")
	}
}

// ------------------------------------------------------------ which one is it

// What both readings of a row have in common: no blanks, no wide or drawn signs,
// which a console and Windows Terminal do not give in the same way.
func rowKey(s string) string {
	return strings.Map(func(r rune) rune {
		if r <= ' ' || r == 0xa0 || r > 0x24ff {
			return -1
		}
		return r
	}, s)
}

func runsText(runs []any) string {
	var b strings.Builder
	for _, r := range runs {
		b.WriteString(r.([]any)[1].(string))
	}
	return b.String()
}

// Row of doc where the screen starts, or -1 when it is not this terminal.
// A few rows may differ: the program goes on writing between the two readings.
func placeOf(screenKeys []string, doc []string) int {
	filled := 0
	for _, k := range screenKeys {
		if k != "" {
			filled++
		}
	}
	if filled < 2 {
		return -1
	}
	best, at := 0, -1
	from := len(doc) - len(screenKeys) - 3
	if from < 0 {
		from = 0
	}
	keys := make([]string, len(doc)-from)
	for i := range keys {
		keys[i] = rowKey(doc[from+i])
	}
	for k := range keys {
		same := 0
		for i, s := range screenKeys {
			if s != "" && k+i < len(keys) && keys[k+i] == s {
				same++
			}
		}
		if same > best {
			best, at = same, from+k
		}
	}
	if best < 2 || best*10 < filled*7 {
		return -1
	}
	return at
}

func docRows(text string, cols int) []string {
	var out []string
	for _, l := range strings.Split(strings.ReplaceAll(text, "\r\n", "\n"), "\n") {
		// a line folded by the terminal comes in one piece
		r := []rune(strings.TrimRight(l, " "))
		for cols > 0 && len(r) > cols && isNarrow(r) {
			out = append(out, strings.TrimRight(string(r[:cols]), " "))
			r = r[cols:]
		}
		out = append(out, string(r))
	}
	return out
}

func isNarrow(r []rune) bool {
	for _, c := range r {
		if c >= 0x1100 && (c < 0x2000 || c > 0x2bff) {
			return false
		}
	}
	return true
}

type wtHistory struct {
	Found bool     `json:"found"`
	Rows  []string `json:"rows"` // above the screen, oldest first
}

func readWtHistory(pid int) (*wtHistory, error) {
	s, err := read(pid, false)
	if err != nil {
		return nil, err
	}
	docs, err := terminalDocs()
	if err != nil {
		return nil, err
	}
	keys := make([]string, len(s.Lines))
	for i, l := range s.Lines {
		keys[i] = rowKey(runsText(l))
	}
	res := &wtHistory{Rows: []string{}}
	for _, d := range docs {
		rows := docRows(d, s.Cols)
		if at := placeOf(keys, rows); at >= 0 {
			if res.Found { // two tabs with the same screen: cannot tell
				return &wtHistory{Rows: []string{}}, nil
			}
			res.Found = true
			res.Rows = rows[:at]
		}
	}
	return res, nil
}
