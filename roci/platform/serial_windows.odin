// SPDX-License-Identifier: 0BSD
//
// Serial ports on Windows: a port is `\\.\COM3`, opened with CreateFile and set with SetCommState (8 data bits, no parity, one stop bit, no
// flow control). Reads and writes wait for a short time at most, set by the timeouts of the port, so the thread can look at what is to be
// sent and whether it was told to stop.
#+build windows
package platform

import "core:strings"
import "core:slice"
import win "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	QueryDosDeviceW :: proc(lpDeviceName: win.LPCWSTR, lpTargetPath: win.LPWSTR, ucchMax: win.DWORD) -> win.DWORD ---
	PurgeComm :: proc(hFile: win.HANDLE, dwFlags: win.DWORD) -> win.BOOL ---
}

// What Windows' headers call these.
MAXDWORD :: win.DWORD(0xFFFFFFFF)
PURGE_TXCLEAR :: win.DWORD(0x0004)
PURGE_RXCLEAR :: win.DWORD(0x0008)

serial_backend_open :: proc(name: string, baud: int) -> (handle: uintptr, problem: Serial_Problem) {
	if baud <= 0 {
		return 0, .Bad_Rate
	}
	// ports above COM9 have to be written with the \\.\ in front, and it does no harm before the others
	path := name if strings.has_prefix(name, "\\\\.\\") else strings.concatenate({"\\\\.\\", name}, context.temp_allocator)
	wide := win.utf8_to_wstring(path, context.temp_allocator)
	port := win.CreateFileW(wide, win.GENERIC_READ | win.GENERIC_WRITE, 0, nil, win.OPEN_EXISTING, win.FILE_ATTRIBUTE_NORMAL, nil)
	if port == win.INVALID_HANDLE_VALUE {
		switch win.GetLastError() {
		case win.ERROR_FILE_NOT_FOUND, win.ERROR_PATH_NOT_FOUND:
			return 0, .Not_Found
		case win.ERROR_ACCESS_DENIED:
			return 0, .Busy // Windows says "denied" for a port another program has open
		}
		return 0, .Not_Found
	}
	settings := win.DCB{DCBlength = size_of(win.DCB)}
	if !win.GetCommState(port, &settings) {
		win.CloseHandle(port)
		return 0, .Not_Found // not a serial port at all
	}
	settings.BaudRate = win.DWORD(baud)
	settings.ByteSize = 8
	settings.Parity = .None
	settings.StopBits = .One
	settings.fBinary = true
	settings.fParity = false
	settings.fOutxCtsFlow = false
	settings.fOutxDsrFlow = false
	settings.fDtrControl = .Enable
	settings.fDsrSensitivity = false
	settings.fOutX = false
	settings.fInX = false
	settings.fNull = false
	settings.fRtsControl = .Enable
	settings.fAbortOnError = false
	if !win.SetCommState(port, &settings) {
		win.CloseHandle(port)
		return 0, .Bad_Rate
	}
	// a read gives what has come at once, or waits for the first byte for SERIAL_READ_WAIT_MS
	timeouts := win.COMMTIMEOUTS{
		ReadIntervalTimeout = MAXDWORD,
		ReadTotalTimeoutMultiplier = MAXDWORD,
		ReadTotalTimeoutConstant = SERIAL_READ_WAIT_MS,
		WriteTotalTimeoutMultiplier = 0,
		WriteTotalTimeoutConstant = 1000,
	}
	win.SetCommTimeouts(port, &timeouts)
	PurgeComm(port, PURGE_TXCLEAR | PURGE_RXCLEAR)
	return uintptr(port), .None
}

serial_backend_read :: proc(handle: uintptr, buf: []byte) -> (n: int, ok: bool) {
	got: win.DWORD
	if !win.ReadFile(win.HANDLE(handle), raw_data(buf), win.DWORD(len(buf)), &got, nil) {
		return 0, false
	}
	return int(got), true
}

serial_backend_write :: proc(handle: uintptr, data: []byte) -> bool {
	sent := 0
	for sent < len(data) {
		wrote: win.DWORD
		if !win.WriteFile(win.HANDLE(handle), raw_data(data[sent:]), win.DWORD(len(data[sent:])), &wrote, nil) || wrote == 0 {
			return false
		}
		sent += int(wrote)
	}
	return true
}

serial_backend_close :: proc(handle: uintptr) {
	win.CloseHandle(win.HANDLE(handle))
}

// The COM ports the system knows: every device name QueryDosDevice lists that is COM and a number.
serial_backend_list :: proc(allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	buffer := make([]u16, 1 << 16, context.temp_allocator)
	size := QueryDosDeviceW(nil, raw_data(buffer), win.DWORD(len(buffer)))
	if size == 0 {
		return out[:]
	}
	start := 0
	for i in 0 ..< int(size) {
		if buffer[i] != 0 {
			continue
		}
		if i > start {
			name, err := win.utf16_to_utf8(buffer[start:i], context.temp_allocator)
			if err == nil && strings.has_prefix(name, "COM") && len(name) > 3 {
				digits := true
				for r in name[3:] {
					digits &&= r >= '0' && r <= '9'
				}
				if digits {
					append(&out, strings.clone(name, allocator))
				}
			}
		}
		start = i + 1
	}
	slice.sort_by(out[:], proc(a, b: string) -> bool {
		if len(a) != len(b) {
			return len(a) < len(b)
		}
		return a < b
	})
	return out[:]
}
