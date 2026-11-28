---
title: "Arduino and Firmata"
summary: "Read an Arduino's sensors and drive its LEDs and servos from a sketch, with the pins as plain values."
weight: 43
---

An Arduino that runs **StandardFirmata** hands its pins to the computer: a sketch reads a knob wired to an analog pin, sees a button pressed, switches an LED on, dims one, turns a servo. You load StandardFirmata onto the board once, from the Arduino IDE (File, Examples, Firmata, StandardFirmata), and after that the board needs no program of its own.

## Connecting

```roci
firmata connect "uno"
```

The label, `"uno"`, names the board from now on. With no `port` the first serial port this computer lists is used, and a board plugged in by USB is listed first; to say which, `firmata connect "uno" port "/dev/ttyACM0"` (see [Serial ports](../42-serial/)). The speed is 57600, which is StandardFirmata's, and `baud` changes it for a board that was set up differently.

An Arduino starts again whenever it is connected, so it takes a second or two to answer. Nothing waits for it: `on firmata open` runs when it has answered and told which pins can do what, and `on firmata close` runs, with the reason, if it never answers (it needs StandardFirmata, at the speed you gave) or is unplugged.

```roci
firmata connect "uno"
on firmata open "uno" [ print "the board is ready" ]
on firmata close "uno" [ print received.text ]
```

## What a pin does

A pin is its number on the board (13 is the LED on an Uno), or for an analog input a text such as `"A0"`. `as` says what it does: `input`, `output`, `pullup` (an input held high, so a button to ground reads 0 when pressed), `analog`, `pwm` or `servo`.

```roci
firmata connect "uno"
pin "uno" 13 as output
pin "uno" 9 as pwm
pin "uno" "A0" as analog
pin "uno" 2 as pullup
```

A sketch can set its pins at the top, as here, before the board has answered: the requests are kept and done the moment it has, in the order written. The board then says if a pin cannot do what was asked (PWM is only on some pins, an analog input is only A0 and its neighbours). If you would rather be told at once, set the pins inside `on firmata open`.

## Driving a pin

`to` drives it: `true` or `false` (or a number, 50 and over being high) for an output, a number from 0 to 100 for a PWM pin, and degrees for a servo.

```roci
firmata connect "uno"
pin "uno" 13 as output
pin "uno" 9 as pwm
pin "uno" 10 as servo

draw [
  pin "uno" 13 to (frame % 60 < 30)
  pin "uno" 9 to (mouse.x / width * 100)
  pin "uno" 10 to (mouse.y / height * 180)
]
```

## Reading a pin

`pin "uno" "A0"`, with no `as` and no `to`, is what the pin reads now: from 0 to 100 for an analog input, and 0 or 100 for a digital one. It is 0 until the board has answered.

```roci
firmata connect "uno"
pin "uno" "A0" as analog

draw [
  background 20
  circle at 320 180 radius (20 + (pin "uno" "A0") * 1.2) fill gold
]
```

`on pin "uno" 2` runs when a pin reads something new, with `received.number` the reading, and with no pin named it runs for every pin of the board, `received.from` saying which. An analog input that does not move runs nothing.

```roci
firmata connect "uno"
pin "uno" 2 as pullup
on pin "uno" 2 [ print received.number ]
```

## From C

`roci_firmata_connect`, `roci_pin_mode`, `roci_pin_write` and `roci_pin_read` are the same, with `ROCI_A(0)` for A0, and `roci_on` with "firmata open", "pin" and "firmata close" hears the board. See [rocinante from C](../40-rocinante-from-c/).
