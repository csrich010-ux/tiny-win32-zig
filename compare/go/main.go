//go:build windows

package main

import (
	"encoding/csv"
	"fmt"
	"os"
	"runtime"
	"syscall"
	"unsafe"
)

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	register = user32.NewProc("RegisterClassW")
	create   = user32.NewProc("CreateWindowExW")
	def      = user32.NewProc("DefWindowProcW")
	get      = user32.NewProc("GetMessageW")
	dispatch = user32.NewProc("DispatchMessageW")
	quit     = user32.NewProc("PostQuitMessage")
	msgbox   = user32.NewProc("MessageBoxW")
)

type wndclass struct {
	style                                uint32
	proc                                 uintptr
	cls, wnd                             int32
	inst, icon, cursor, brush, menu, nam uintptr
}

type msg struct {
	h    uintptr
	m    uint32
	w, l uintptr
	t    uint32
	x, y int32
	p    uint32
}

func s(t string) uintptr {
	p, _ := syscall.UTF16PtrFromString(t)
	return uintptr(unsafe.Pointer(p))
}

func save() (int, error) {
	list, err := os.ReadDir(".")
	if err != nil {
		return 0, err
	}
	f, err := os.Create("list.csv")
	if err != nil {
		return 0, err
	}
	defer f.Close()
	f.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(f)
	w.UseCRLF = true
	w.Write([]string{"name", "size"})
	n := 0
	for _, e := range list {
		i, err := e.Info()
		if err != nil || e.IsDir() {
			continue
		}
		w.Write([]string{e.Name(), fmt.Sprint(i.Size())})
		n++
	}
	w.Flush()
	return n, w.Error()
}

func proc(h uintptr, m uint32, w, l uintptr) uintptr {
	switch m {
	case 0x111:
		if n, err := save(); err != nil {
			msgbox.Call(h, s(err.Error()), s("List files"), 0x10)
		} else {
			msgbox.Call(h, s(fmt.Sprintf("%d files", n)), s("List files"), 0x40)
		}
	case 0x2:
		quit.Call(0)
	default:
		r, _, _ := def.Call(h, uintptr(m), w, l)
		return r
	}
	return 0
}

func main() {
	runtime.LockOSThread()
	c := wndclass{proc: syscall.NewCallback(proc), brush: 16, nam: s("w")}
	register.Call(uintptr(unsafe.Pointer(&c)))
	h, _, _ := create.Call(0, s("w"), s("List files"), 0x10CA0000, 200, 200, 256, 139, 0, 0, 0, 0)
	create.Call(0, s("BUTTON"), s("Save list.csv"), 0x50000000, 60, 30, 120, 32, h, 1, 0, 0)
	var m msg
	for {
		r, _, _ := get.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(r) <= 0 {
			return
		}
		dispatch.Call(uintptr(unsafe.Pointer(&m)))
	}
}
