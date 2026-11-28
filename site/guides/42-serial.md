---
title: "Serial ports"
summary: "Talk to an Arduino or any device that sends lines of text over a USB cable: open a port, read the numbers it prints, send it a line."
weight: 42
---

A board plugged into the computer by USB, such as an Arduino, shows up as a serial port: a wire that carries bytes both ways. rocinante reads it a line at a time, which is what a board's `Serial.println` sends, so the numbers a sensor prints are in your sketch a moment later.

## Opening a port

```roci
serial open "board" baud 115200
```

The label, `"board"`, names the port from now on. `baud` is its speed in bits a second, and it has to be the one the board's own sketch started its `Serial` at (`Serial.begin(115200)`); it is 9600 if you leave it out. With no `port` the first one this computer lists is opened, and a board plugged in by USB is listed first, so for one board that is all you write. To say which, give its name:

```roci
serial open "board" port "/dev/ttyACM0" baud 115200
```

On a Mac the name looks like `/dev/cu.usbmodem1101`, on Linux `/dev/ttyACM0` or `/dev/ttyUSB0`, on Windows `COM3`. `serial ports` lists the ones this computer has:

```roci
for each name in serial ports [ print name ]
```

Opening a port does not wait, and it does not fail on the spot: `on serial open` runs when the port is open, and `on serial close` runs, with the reason in `received.text`, when it could not be opened (there is no such port, another program has it, the system does not let you) or when it ends later, such as when the board is unplugged.

```roci
serial open "board" baud 115200
on serial open "board" [ print ("listening to " + received.from) ]
on serial close "board" [ print ("the board is gone: " + received.text) ]
```

An Arduino starts again whenever a program opens its port, so it takes a second or two before it says anything. Saving the sketch again does not open the port a second time: the same label, port and speed is left alone, and a different port replaces it.

## Reading

`on serial "board"` runs for each line that arrives. `received.text` is the line, and `received.number` and `received.numbers` are the numbers in it: a board that prints `512` gives `received.number` of 512, and one that prints `512 17 1023` (or `512,17,1023`) gives all three in `received.numbers`. Anything that is not a number, a name or a unit, is left out, and a line with no numbers has a `number` of 0.

```roci
serial open "board" baud 115200
level = 0

on serial "board" [
  level = received.number / 1023 * 100
]

draw [
  background 20
  circle at 320 180 radius level fill gold
]
```

The matching Arduino sketch:

```
void setup() { Serial.begin(115200); }
void loop() { Serial.println(analogRead(A0)); delay(20); }
```

## Sending

`serial send "board" "led on"` sends a line: the text and a newline after it, which is what `Serial.readStringUntil('\n')` waits for. A list of numbers from 0 to 255 sends exactly those bytes, for a device that speaks bytes and not lines:

```roci
serial open "board" baud 9600
on serial open "board" [
  serial send "board" "led on"
  serial send "board" [ 255 0 128 ]
]
```

## Closing

`serial close "board"` closes the port, and `on serial close` runs once. At most eight ports are open at once.

## When it does not open

- **Linux:** the port belongs to a group, often `dialout` or `uucp`, and you have to be in it: `sudo usermod -aG dialout $USER`, then log in again. The close message says "the system does not let this program use the port".
- **Windows and Mac:** another program that has the port open (the Arduino IDE's Serial Monitor) keeps it from you. Close it there first.
- **The speed is wrong** and what arrives is nonsense: use the same `baud` as the board's `Serial.begin`.
- Phones have no serial ports a program can open.

## From C

`roci_serial_open`, `roci_serial_send`, `roci_serial_close`, `roci_serial_port_count` and `roci_serial_port_name` are the same, and `roci_on` with "serial open", "serial" and "serial close" and the label hears them. See [rocinante from C](../40-rocinante-from-c/).
