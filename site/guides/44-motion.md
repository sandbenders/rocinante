---
title: "Motion sensors"
summary: "Read which way a phone is tilted and how fast it turns, to roll a ball, steer a car or shake something."
weight: 44
---

A phone or a tablet knows how it is held. rocinante gives a sketch two values for it, `accelerometer` and `gyroscope`, each a vector of three numbers that is always the latest reading, as `mouse` is.

## Which way is down

`accelerometer` is which way gravity pulls on the device, in the units of gravity, along the screen's own axes: x to the right, y down the screen, z into the screen. Lying flat on a table with the screen up it reads `{ 0, 0, 1 }`. Held upright in front of you it reads `{ 0, 1, 0 }`. Tilt it to the right and x becomes positive, so a ball that moves by `accelerometer.x` and `accelerometer.y` rolls the way the phone is tilted:

```roci
ball = { 200, 300 }
speed = { 0, 0 }

draw [
  background 24
  speed = (speed + { accelerometer.x, accelerometer.y } * 0.7) * 0.985
  ball = ball + speed
  circle at ball radius 26 fill gold
]
```

A shake shows as a reading well above 1 for a moment. The axes follow the screen: when the phone turns to landscape, x is still to the right of the screen and y still down it.

## How fast it turns

`gyroscope` is how fast the device is turning, in degrees a second, about the same three axes. A turn that looks clockwise to you, as the phone is held, is positive about z, which is how `turn` counts, so a needle turns with the phone:

```roci
draw [
  background 24
  push [
    move { 200, 200 }
    turn gyroscope.z
    stroke tomato
    thickness 4
    line from { 0, 0 } to { 0, 0 - 60 }
  ]
]
```

## On a computer

A computer has neither sensor, so both read `{ 0, 0, 0 }`, as does a run with no screen. A sketch that should work on both can notice that and use the mouse, as `examples/tilt` does. A gamepad's own motion sensor (a PS4, PS5 or Switch controller) is not read yet.

## From C

`roci_accelerometer()` and `roci_gyroscope()` give the same vectors. See [rocinante from C](../40-rocinante-from-c/).
