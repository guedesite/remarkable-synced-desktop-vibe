package main

import (
	"syscall"
	"unsafe"
)

// Clipboard watching for Paper Desk's clipboard history: the sequence number
// is cheap to poll; the content is read only when it changes.
var (
	pGetClipboardSequenceNumber = u32.NewProc("GetClipboardSequenceNumber")
	pOpenClipboard              = u32.NewProc("OpenClipboard")
	pCloseClipboard             = u32.NewProc("CloseClipboard")
	pGetClipboardData           = u32.NewProc("GetClipboardData")
	pIsClipboardFormatAvailable = u32.NewProc("IsClipboardFormatAvailable")
	pGlobalLock                 = k32.NewProc("GlobalLock")
	pGlobalUnlock               = k32.NewProc("GlobalUnlock")
	pGlobalSize                 = k32.NewProc("GlobalSize")
	pDragQueryFileW             = syscall.NewLazyDLL("shell32.dll").NewProc("DragQueryFileW")
	pRegisterClipboardFormatW   = u32.NewProc("RegisterClipboardFormatW")
)

// Formats password managers (KeePass, Bitwarden, 1Password, browsers...) put
// next to a copied secret so clipboard histories leave it out.
var secretFormats = []string{"ExcludeClipboardContentFromMonitorProcessing", "Clipboard Viewer Ignore", "CanIncludeInClipboardHistory"}

func clipFormat(name string) uintptr {
	p, _ := syscall.UTF16PtrFromString(name)
	r, _, _ := pRegisterClipboardFormatW.Call(uintptr(unsafe.Pointer(p)))
	return r
}

const (
	cfUnicodeText = 13
	cfHDrop       = 15
	cfBitmap      = 2
)

type clipContent struct {
	Seq   uint32   `json:"seq"`
	Text  string   `json:"text"`
	Files []string `json:"files"`
	Image  bool     `json:"image"`
	Secret bool     `json:"secret"`
}

func clipSeq() uint32 {
	r, _, _ := pGetClipboardSequenceNumber.Call()
	return uint32(r)
}

func clipRead() clipContent {
	c := clipContent{Seq: clipSeq(), Files: []string{}}
	if r, _, _ := pOpenClipboard.Call(0); r == 0 {
		return c
	}
	defer pCloseClipboard.Call()
	for _, n := range secretFormats {
		if f := clipFormat(n); f != 0 {
			if r, _, _ := pIsClipboardFormatAvailable.Call(f); r != 0 {
				c.Secret = true
				return c // never read the secret itself
			}
		}
	}
	if r, _, _ := pIsClipboardFormatAvailable.Call(cfHDrop); r != 0 {
		if h, _, _ := pGetClipboardData.Call(cfHDrop); h != 0 {
			n, _, _ := pDragQueryFileW.Call(h, 0xFFFFFFFF, 0, 0)
			for i := uintptr(0); i < n && i < 500; i++ {
				buf := make([]uint16, 1024)
				l, _, _ := pDragQueryFileW.Call(h, i, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
				c.Files = append(c.Files, syscall.UTF16ToString(buf[:l]))
			}
		}
	}
	if r, _, _ := pIsClipboardFormatAvailable.Call(cfUnicodeText); r != 0 {
		if h, _, _ := pGetClipboardData.Call(cfUnicodeText); h != 0 {
			p, _, _ := pGlobalLock.Call(h)
			if p != 0 {
				size, _, _ := pGlobalSize.Call(h)
				n := int(size / 2)
				if n > 1<<20 {
					n = 1 << 20
				}
				s := unsafe.Slice((*uint16)(unsafe.Pointer(p)), n)
				c.Text = syscall.UTF16ToString(s)
				pGlobalUnlock.Call(h)
			}
		}
	}
	if r, _, _ := pIsClipboardFormatAvailable.Call(cfBitmap); r != 0 {
		c.Image = true
	}
	return c
}
