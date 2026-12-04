---
title: "Getting started"
summary: "Installing rocinante, making a sketch folder, and running it."
weight: 1
---

A rocinante program is called a **sketch**. You write it in a plain text file, `sketch.roci`, and the `roci` program runs it in a window. While it runs, every time you save the file the window changes to match.

## Installing

Each release has a download for your system with everything `roci run` needs inside, so nothing has to be built first. Releases are on the [releases page](https://github.com/sandbenders/rocinante/releases).

### macOS (Apple silicon)

```
brew tap sandbenders/rocinante
brew install rocinante-lang
```

or the install script, which also works on Linux, FreeBSD and OpenBSD (replace `<version>` with the release, for example `2026.1.0-alpha`):

```
curl -fsSL https://github.com/sandbenders/rocinante/releases/download/v<version>/install.sh | sh
```

The script checks the download against the release's `SHA256SUMS`, keeps everything in `~/.local/share/rocinante` and puts a link to `roci` in `~/.local/bin`, which has to be on your `PATH`. The Mac download needs macOS 15 or newer. It is not signed with a developer certificate yet; Homebrew and the script do not mark it as downloaded from the internet, so macOS opens it without asking.

### Linux (x86-64 and arm64)

Use the install script above. The download is built on Debian 12, so it needs glibc 2.36 or newer (Debian 12, Ubuntu 24.04, Fedora 37 and newer). The releases page also has a `.deb`, an `.rpm` and an Arch package, all named `rocinante-lang`, which pull in what they need. Each puts the program in `/opt/rocinante` and a `roci` command in `/usr/bin`, and none touches your system's SDL3. Download the one for your computer, then:

```
sudo apt install ./rocinante-lang_<version>_amd64.deb
sudo dnf install ./rocinante-lang-<version>.x86_64.rpm
sudo pacman -U rocinante-lang-<version>-x86_64.pkg.tar.zst
```

(`apt` for Debian, Ubuntu and what comes from them, `dnf` for Fedora, `pacman` for Arch; an arm64 computer takes the `arm64` or `aarch64` file.) `clang` is recommended and not required: only compiling a sketch needs it, and `roci doctor` says so when it is missing.

### FreeBSD and OpenBSD

Use the install script above, or the package `rocinante-lang` on the releases page. These systems keep SDL3 and a few libraries in packages of their own, and the download's `README.txt` names them; `pkg add` and `pkg_add` fetch them for you when you install the package. The FreeBSD file name says the system and the processor, and the OpenBSD one is the package's own name, which `pkg_add` insists on:

```
pkg add ./rocinante-lang-<version>-freebsd<14 or 15>-amd64.pkg
pkg_add -D unsigned ./rocinante-lang-<version>.tgz
```

The version in a package's name is written the way the system wants it: `2026.1.1.alpha` on FreeBSD and `2026.1.1alpha` on OpenBSD, for the release `2026.1.1-alpha`. The OpenBSD package is not signed, hence `-D unsigned`. Both packages also install `git`, `gmake` and LLVM, because `roci` builds its Odin on the spot, once, the first time a sketch is compiled.

### Windows

With [Scoop](https://scoop.sh), in PowerShell:

```
scoop bucket add rocinante https://github.com/sandbenders/scoop-rocinante
scoop install rocinante/rocinante-lang
```

Scoop installs for you alone, needs no administrator, and `scoop update rocinante-lang` brings each new release. If you do not have Scoop yet, its [home page](https://scoop.sh) has the two lines that install it; run them in a terminal that is **not** an administrator's.

Or download the installer, `rocinante-<version>-windows-amd64-setup.exe`, from the releases page and run it. It installs into Program Files for everyone on the computer and puts `roci` on your `PATH`, so open a **new** terminal afterwards; it is removed from Settings, Apps. The zip next to it is the same program for a folder of your own. Windows may say the publisher is unknown, because the download is not signed with a certificate yet. A package for `winget` is on its way and will be `winget install Sandbenders.RocinanteLang` once Microsoft's catalogue accepts it.

Use one of them, not both: each puts its own `roci` on your `PATH`.

### Moving from the first alpha

The first alpha's packages were called `rocinante` (Linux, Homebrew, Scoop) and `roci` (FreeBSD and OpenBSD); from the second on every package is `rocinante-lang`. Homebrew renames it for you (`brew update && brew upgrade`), and the Linux packages replace the old one when you install them over it. Scoop, FreeBSD and OpenBSD need the old one removed first: `scoop uninstall rocinante`, `pkg delete roci`, `pkg_delete roci`. Your sketches and `~/rocinante` are not touched.

### What else you need

Running a sketch needs nothing more. Compiling one into a program of its own (`roci run --compile`, `roci package`) needs your system's C tools: Xcode's command-line tools (`xcode-select --install`) on a Mac, `clang` on Linux, FreeBSD and OpenBSD, and Build Tools for Visual Studio on Windows. `roci doctor` says what is missing and how to get it. The Odin compiler that does the work is fetched once by `roci` itself into its own folder and never touches an Odin you have.

### Some sketches to play with

```
roci examples
roci run ~/rocinante/examples/circle
```

`roci examples` copies the examples into `~/rocinante/examples` (`%USERPROFILE%\rocinante\examples` on Windows), where you can change them; it never writes over a file you changed. The install script does this for you.

### Building from source

To work on rocinante itself, clone the [repository](https://github.com/sandbenders/rocinante) and follow its [building notes](https://github.com/sandbenders/rocinante/blob/main/docs/building.md), which list what to install on each system.

## Your first sketch

```
roci new my-sketch
cd my-sketch
roci run
```

`roci new` makes a folder with a sketch in it, and `roci run` opens a window and draws it. The sketch is one line:

```roci
circle at 100 100 radius 50
```

Open `sketch.roci` in any text editor, put this line under the first one, and save:

```roci
circle at 100 100 radius 50
rect at 200 60 size 160 90 fill orange
```

The window changes straight away; you do not have to run it again. Leave `roci run` going while you work.

## When something is wrong

Make a mistake on purpose: change `circle` to `circel` and save. The window keeps the last good picture and shows, across the top, what went wrong, and the terminal says the same:

```message
── I don't know the word `circel` ────────────────────── sketch.roci:1:1

1 │ circel at 100 100 radius 50
  │ ^^^^^^

A line starts with a verb, a keyword or a name, and I don't know `circel`. Check the spelling, or teach the word with `learn`.

Did you mean:  circle at 100 100 radius 50
```

Every message says where the problem is, what it is in plain words, and shows a line that would work. Put the word right, save, and the picture comes back. The [messages](../../messages/) page lists them all.

## Other things `roci` does

| Command | What it does |
|---|---|
| `roci run sketch.roci` | runs a sketch file, or a folder's `sketch.roci` |
| `roci check sketch.roci` | says what is wrong without opening a window |
| `roci fmt` | rewrites every sketch in the folder in the house style |
| `roci man circle` | shows how a word is written |
| `roci test` | runs the checks a sketch carries and compares its picture with the stored one ([guide](../13-checks-and-snapshots/)) |
| `roci new name`, `roci init` | make a sketch folder, or one here |
| `roci add photo.png` | copies a file into the sketch's `assets` |

Two keys work in every sketch window:

| What it does | Windows, Linux, FreeBSD, OpenBSD | macOS |
|---|---|---|
| start the sketch again from its first line | Ctrl+R | Cmd+R |
| close the sketch | Ctrl+Q | Cmd+Q |
