// SPDX-License-Identifier: 0BSD
//
// Serial ports on macOS, Linux, FreeBSD and OpenBSD: a port is a device file made raw with termios (8 data bits, no parity, one stop bit,
// no flow control, no echo or translation of any kind), opened without waiting for a carrier and read with `poll`, so a read can give up
// after a moment and let the thread look at what is to be sent.
#+build linux, darwin, freebsd, openbsd, netbsd
package platform

import "core:c"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/posix"

// The speed value termios wants for a rate. macOS and the BSDs take the rate itself; Linux takes its own numbers, which the C library's
// header names B57600 and so on, and its standard rates are all there are (an Arduino uses 9600, 57600 or 115200).
@(private)
serial_speed :: proc(baud: int) -> (speed: posix.speed_t, ok: bool) {
	when ODIN_OS == .Linux {
		switch baud {
		case 1200:    return posix.speed_t(0o11), true
		case 2400:    return posix.speed_t(0o13), true
		case 4800:    return posix.speed_t(0o14), true
		case 9600:    return posix.speed_t(0o15), true
		case 19200:   return posix.speed_t(0o16), true
		case 38400:   return posix.speed_t(0o17), true
		case 57600:   return posix.speed_t(0o10001), true
		case 115200:  return posix.speed_t(0o10002), true
		case 230400:  return posix.speed_t(0o10003), true
		case 460800:  return posix.speed_t(0o10004), true
		case 500000:  return posix.speed_t(0o10005), true
		case 576000:  return posix.speed_t(0o10006), true
		case 921600:  return posix.speed_t(0o10007), true
		case 1000000: return posix.speed_t(0o10010), true
		case 1500000: return posix.speed_t(0o10012), true
		case 2000000: return posix.speed_t(0o10013), true
		}
		return posix.speed_t(0), false
	} else {
		return posix.speed_t(baud), baud > 0
	}
}

serial_backend_open :: proc(name: string, baud: int) -> (handle: uintptr, problem: Serial_Problem) {
	speed, speed_ok := serial_speed(baud)
	if !speed_ok {
		return 0, .Bad_Rate
	}
	path := name if strings.has_prefix(name, "/") else strings.concatenate({"/dev/", name}, context.temp_allocator)
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	fd := posix.open(cpath, {.RDWR, .NOCTTY, .NONBLOCK})
	if fd < 0 {
		#partial switch posix.errno() {
		case .ENOENT, .ENODEV, .ENXIO:
			return 0, .Not_Found
		case .EACCES, .EPERM:
			return 0, .Not_Allowed
		case .EBUSY:
			return 0, .Busy
		}
		return 0, .Not_Found
	}
	settings: posix.termios
	if posix.tcgetattr(fd, &settings) != .OK {
		posix.close(fd)
		return 0, .Not_Found // not a terminal at all
	}
	// raw: what goes in and out is the bytes, nothing else
	settings.c_iflag = {}
	settings.c_oflag = {}
	settings.c_lflag = {}
	settings.c_cflag = transmute(posix.CControl_Flags)posix.tcflag_t(posix.CS8 | posix.CREAD | posix.CLOCAL) // 8N1, no hang up when it is closed
	settings.c_cc[posix.Control_Char.VMIN] = 0
	settings.c_cc[posix.Control_Char.VTIME] = 0
	if posix.cfsetispeed(&settings, speed) != .OK || posix.cfsetospeed(&settings, speed) != .OK {
		posix.close(fd)
		return 0, .Bad_Rate
	}
	if posix.tcsetattr(fd, .TCSANOW, &settings) != .OK {
		posix.close(fd)
		return 0, .Not_Allowed
	}
	posix.tcflush(fd, .TCIOFLUSH)
	return uintptr(fd), .None
}

// Waits up to SERIAL_READ_WAIT_MS for bytes and reads what there is. `ok` is false when the device is gone.
serial_backend_read :: proc(handle: uintptr, buf: []byte) -> (n: int, ok: bool) {
	fd := posix.FD(handle)
	waiting := posix.pollfd{fd = fd, events = {.IN}}
	ready := posix.poll(&waiting, 1, SERIAL_READ_WAIT_MS)
	if ready < 0 {
		return 0, posix.errno() == .EINTR
	}
	if ready == 0 {
		return 0, true
	}
	if .HUP in waiting.revents || .ERR in waiting.revents || .NVAL in waiting.revents {
		// what is left in the buffer is read before the port is called gone
		if .IN not_in waiting.revents {
			return 0, false
		}
	}
	got := posix.read(fd, raw_data(buf), c.size_t(len(buf)))
	if got < 0 {
		#partial switch posix.errno() {
		case .EAGAIN, .EINTR:
			return 0, true
		}
		return 0, false
	}
	if got == 0 {
		return 0, true // a terminal that gives nothing yet
	}
	return int(got), true
}

serial_backend_write :: proc(handle: uintptr, data: []byte) -> bool {
	fd := posix.FD(handle)
	sent: int = 0
	tries := 0
	for sent < len(data) {
		wrote := posix.write(fd, raw_data(data[sent:]), c.size_t(len(data[sent:])))
		if wrote < 0 {
			#partial switch posix.errno() {
			case .EAGAIN, .EINTR:
				// the device's buffer is full: wait for room, for a second at most
				ready := posix.pollfd{fd = fd, events = {.OUT}}
				posix.poll(&ready, 1, 100)
				tries += 1
				if tries > 10 {
					return false
				}
				continue
			}
			return false
		}
		sent += int(wrote)
	}
	return true
}

serial_backend_close :: proc(handle: uintptr) {
	posix.close(posix.FD(handle))
}

// The device files of serial ports in /dev, by the names each system gives them: USB boards first.
serial_backend_list :: proc(allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	entries, err := os.read_all_directory_by_path("/dev", context.temp_allocator)
	if err != nil {
		return out[:]
	}
	prefixes := [?]string{"cu.usbmodem", "cu.usbserial", "cu.wchusbserial", "cu.SLAB_USBtoUART", "ttyACM", "ttyUSB", "cuaU", "ttyU", "cu.", "ttyAMA", "ttyS"}
	for prefix, rank in prefixes {
		found := make([dynamic]string, context.temp_allocator)
		for entry in entries {
			if !strings.has_prefix(entry.name, prefix) {
				continue
			}
			// the callout devices of a Mac, `cu.`, are the ones to open; `tty.` ones wait for a carrier. Bluetooth and the like are no board.
			if rank >= 8 && (strings.contains(entry.name, "Bluetooth") || strings.contains(entry.name, "debug-console") || strings.contains(entry.name, "wlan")) {
				continue
			}
			full := strings.concatenate({"/dev/", entry.name}, allocator)
			duplicate := false
			for have in out {
				if have == full {
					duplicate = true
				}
			}
			if duplicate {
				delete(full, allocator)
			} else {
				append(&found, full)
			}
		}
		slice.sort(found[:])
		append(&out, ..found[:])
	}
	return out[:]
}
