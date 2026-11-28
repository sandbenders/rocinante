// SPDX-License-Identifier: 0BSD
//
// Serial ports on a system that has none a program can open (the web, and anything else not listed beside this file): every open fails and
// says so, and the list is empty.
#+build !linux
#+build !darwin
#+build !freebsd
#+build !openbsd
#+build !netbsd
#+build !windows
package platform

serial_backend_open :: proc(name: string, baud: int) -> (handle: uintptr, problem: Serial_Problem) {
	return 0, .Unavailable
}

serial_backend_read :: proc(handle: uintptr, buf: []byte) -> (n: int, ok: bool) {
	return 0, false
}

serial_backend_write :: proc(handle: uintptr, data: []byte) -> bool {
	return false
}

serial_backend_close :: proc(handle: uintptr) {}

serial_backend_list :: proc(allocator := context.allocator) -> []string {
	return make([]string, 0, allocator)
}
