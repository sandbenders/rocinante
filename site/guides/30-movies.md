---
title: "Movies"
summary: "load a movie file and it is a picture that plays: draw it, fill shapes with it, and play, pause, rewind and set it."
weight: 30
---

A movie is a picture that changes as it plays. `load` finds the file by name in `assets/`, as it does for pictures and sounds, and gives something that goes wherever a picture goes: `image` draws it, `fill` paints a shape with it, `flip`, `resize` and the other picture verbs take the picture it shows at that moment.

```roci
clip = load "zoom.mpg"
loop clip
draw [
  image clip at 20 20
]
```

A loaded movie waits on its first picture until it is told to play.

## Which files

rocinante plays **MPEG-1** movies, files ending in `.mpg` or `.mpeg`, with their sound (MPEG audio, the kind ffmpeg calls `mp2`). If you have a video in another format, ffmpeg turns it into one:

```
ffmpeg -i holiday.mp4 -c:v mpeg1video -b:v 2000k -c:a mp2 -b:a 192k holiday.mpg
```

`roci add holiday.mpg` copies it into `assets/videos`. A bigger bit rate (`-b:v`) makes a sharper picture and a bigger file. Leave out `-c:a mp2 -b:a 192k` and put `-an` there for a movie with no sound. 

### AV1 and VP9

rocinante also plays **AV1** and **VP9** (and VP8), in `.webm` and `.mp4` files, the formats web browsers and phones make and play. They load the same way and every word of this guide works on them; `examples/video` plays the same zoom as VP9 and as AV1, side by side:

```roci
clip = load "holiday.webm"
loop clip
```

```
ffmpeg -i holiday.mov -c:v libvpx-vp9 -b:v 1M -c:a libopus holiday.webm
ffmpeg -i holiday.mov -c:v libsvtav1 -crf 35 -c:a aac holiday.mp4
```

Their sound plays with the picture, with the same words as any movie's: a `.webm` or `.mkv` whose sound is Opus (what `ffmpeg -c:a libopus` makes) always, and a `.mp4`, `.m4v` or `.mov` whose sound is AAC where the system has an AAC decoder (a Mac, Windows and Android; on Linux and the BSDs such a movie plays without sound, and `ffmpeg -i holiday.mp4 -c:v copy -c:a libopus holiday.mkv` gives it one). A movie whose sound is Vorbis, MP3 or anything else plays without it, and its `volume` and `pan` read 100 and 0 as for any movie with no sound. H.264 and HEVC, the kinds most phones and cameras record, are read on a Mac, by the system's own decoder (rocinante carries none of its own, since the system pays for their licences), in `.mp4`, `.m4v`, `.mov` and `.mkv` files, with the same words as any other movie; on other systems they are not read yet, and ffmpeg turns them into VP9 or AV1 as above. These two decoders are built when rocinante is, and a computer that lacks the tools for them (`meson`, `ninja` and `make`, and `nasm` on an Intel or AMD processor) builds rocinante without them, and says so; a movie of these kinds then says it cannot be read.

A file that is not a movie says so, once, and the sketch carries on with a movie that draws nothing:

```message
── `broken.mpg` is not a movie I can read ────────────── sketch.roci:1:8

1 │ clip = load "broken.mpg"
  │        ^^^^^^^^^^^^^^^^^

I play MPEG-1 movies (`.mpg`, picture and sound) and AV1, VP9 and VP8 movies (`.webm`, `.mp4` or `.mkv`, picture only for now), and on a Mac H.264 and HEVC ones too, and `broken.mpg` is another kind of file, or it is damaged. The movie draws nothing, and the sketch carries on. ffmpeg can make one from any video: `ffmpeg -i in.mov -c:v libvpx-vp9 -an out.webm`.

Load one I can read:  clip = load "broken.mpg"
```

## Playing

The verbs are the ones sounds have:

- `play clip` plays it once, from where it is, or from its start when it had come to its end;
- `loop clip` plays it over and over;
- `pause clip` holds it on its picture, and `play` goes on from there;
- `rewind clip` puts it back at its start, and `rewind clip by 2` two seconds back; a movie that plays goes on playing;
- `forward clip by 2` puts it two seconds on;
- `set clip at 10 speed 2 loop true` puts it ten seconds in, plays it at twice the speed and makes it loop. `speed 1` is as filmed, and `speed 0` holds the picture without pausing.

`play clip speed 0.5` and `loop clip speed 2` take the speed too.

## The sound

A movie that has a sound plays it with the picture, and the verbs above move both: `pause` holds the sound, `rewind` and `forward` and `set clip at` move it, `loop` loops it. The picture follows the sound's clock, as players do, so the two stay together, and if the sound has to wait for a moment the picture waits with it. A movie that has no sound moves by the time each frame took.

`volume` (0 to 100) and `pan` (-100 left, 100 right) are the words sounds have:

```roci
clip = load "holiday.mpg"
play clip volume 60
on key "m" [ set clip volume 0 ]
on key "l" [ set clip pan -100 ]
```

`clip.volume` and `clip.pan` read them. A movie that has no sound reads 100 and 0 and takes the words without complaint, so a sketch does not have to know which kind it was given. `speed` changes the pitch of the sound with the speed, as it does for a sound file.

A movie reads `clip.playing`, `clip.at` (seconds from its start), `clip.length`, `clip.speed`, `clip.loop`, `clip.volume`, `clip.pan`, and `clip.width` and `clip.height` like any picture. These can be read and not changed: `set` and the verbs above are how a movie is moved.

```roci
clip = load "zoom.mpg"
loop clip
on key "space" [
  if clip.playing [ pause clip ] else [ play clip ]
]
on mouse down [ set clip at 0 ]
draw [
  image clip at 20 20
  fill gold
  rect at 20 340 size (360 * clip.at / clip.length) 10
]
```

## How it keeps time

A movie with no sound moves on by the time each frame took, so it plays at the right speed whatever the frame rate is; one with a sound follows it, which comes to the same. A headless run (`roci run --frames`, `roci test`) takes a sixtieth of a second a frame (or one frame at the rate the sketch asked for with `fps`), so a picture of a movie is the same on every computer. A movie nobody draws is still decoded while it plays, and costs nothing else.

A movie value is the movie itself, not one of its pictures: `still = clip` is the movie too, and draws what the movie shows when `still` is drawn. A picture that must stay as it was is made with one of the picture verbs (`crop still at 0 0 size 160 96` keeps a copy as it is now, for example).
