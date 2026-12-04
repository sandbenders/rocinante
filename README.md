<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/rocinante-wordmark-dark.svg">
    <img src="docs/logo/rocinante-wordmark.svg" alt="rocinante" width="360">
  </picture>
</h1>

> _Y así, después de muchos nombres que formó, borró y quitó, añadió, deshizo y tornó a hacer en su memoria e imaginación, al fin le vino a llamar Rocinante: nombre, a su parecer, alto, sonoro y significativo de lo que había sido cuando fue rocín, antes de lo que ahora era, que era antes y primero de todos los rocines del mundo._
>
> Miguel de Cervantes, _El ingenioso hidalgo don Quijote de la Mancha_, Part I, Chapter 1 (1605)[^expanse]

```
circle at 100 100 radius 50
```

That line is a complete rocinante sketch. Run it and a window opens with a circle in it.

rocinante is an open-source creative coding framework with its own easy to learn and powerful language. It comes out of years of working with [Processing](https://processing.org/), [openFrameworks](https://openframeworks.cc/) and [Cinder](https://libcinder.org/), and it borrows the turtle, ideas and also some syntax from [Logo](https://el.media.mit.edu/logo-foundation/). You write a line and get a picture, mistakes come with a plain explanation, and when you save the file the running sketch updates.

## Documentation

All of it is at <https://rocinante-lang.org/>, built from this repository.

- [Getting started](https://rocinante-lang.org/guides/01-getting-started/): install, run a first sketch, the `roci` command.
- [Guides](https://rocinante-lang.org/guides/): shapes and color, movement, input, lists, your own verbs, text, widgets, 3D, sound and more, one topic at a time.
- [Reference](https://rocinante-lang.org/reference/): every word, with an example and the picture it draws.
- [Examples](https://rocinante-lang.org/examples/): every sketch in `examples/`, running, with its code.
- [Errors](https://rocinante-lang.org/messages/): every message rocinante can give, and how to fix it.
- [FAQ](https://rocinante-lang.org/faq/): why not Processing, Python or OpenGL, why Logo, where the objects are, and who is behind it.
- [MANIFESTO.md](MANIFESTO.md): why it exists.

## Status

An alpha. The language, the `roci` command (`run`, `check`, `fmt`, `man`, `test`, `new`, `get`), 2D and 3D drawing, text, pictures, shaders, widgets with screen readers, sound, MIDI and OSC all work, on macOS, Linux, FreeBSD, OpenBSD and Windows, and on an iPhone and an Android phone (`roci run --compile --target ios|android` puts a compiled sketch on a phone that is plugged in). `roci package` makes an app of a sketch for macOS, Linux, FreeBSD, OpenBSD, Windows, Android and the iPhone. What each phase built and measured is in [docs/phases.md](docs/phases.md).

## Installing

A release has a download for each system, with everything `roci run` needs inside, so nothing has to be built or installed first. `roci doctor` says what a system still lacks for compiling or packaging a sketch; the pinned Odin is fetched once by `roci` itself, into its own folder, and never touches an Odin you have.

| System | Install |
|---|---|
| macOS (Apple silicon) | `brew tap sandbenders/rocinante && brew install rocinante-lang` (or the install script below) |
| Linux (x86-64 and arm64), FreeBSD, OpenBSD | `curl -fsSL https://github.com/sandbenders/rocinante/releases/download/v<version>/install.sh \| sh` |
| Linux packages | the `.deb`, `.rpm` or Arch package `rocinante-lang` of the releases page, installed with `apt`, `dnf` or `pacman` |
| FreeBSD (x86-64) | `pkg add ./rocinante-lang-<version>-freebsd-amd64.pkg` from the releases page (the version has a dot where the release has a hyphen: `2026.1.1.alpha`) |
| OpenBSD (x86-64) | `pkg_add -D unsigned ./rocinante-lang-<version>-openbsd-amd64.tgz` from the releases page (the package is unsigned; the version has no hyphen: `2026.1.1alpha`) |
| Windows | `scoop bucket add rocinante https://github.com/sandbenders/scoop-rocinante` then `scoop install rocinante/rocinante-lang`, or the installer (`-setup.exe`) or the zip from the releases page; `winget install Sandbenders.RocinanteLang` once Microsoft's catalogue accepts it |

`roci examples` copies the examples into `~/rocinante/examples`, where you can run and change them (`roci run ~/rocinante/examples/circle`); the install script does it for you. The install script checks the download against the release's `SHA256SUMS` and keeps everything in `~/.local/share/rocinante`, with a link to `roci` in `~/.local/bin`. The releases page has the plain archives too.

The Linux download is built on Debian 12, so it needs glibc 2.36 or newer (Debian 12, Ubuntu 24.04, Fedora 37 and newer), and a `clang` for compiling a sketch (`roci run` itself needs nothing). The Mac download is for Apple silicon and is built on macOS 15, so it needs macOS 15 or newer. It is not signed with a developer certificate yet: Homebrew and the install script do not mark it as downloaded from the internet, so macOS opens it without asking, but an archive saved from the releases page in a browser is marked, and `xattr -dr com.apple.quarantine <folder>` clears that. The package is called `rocinante-lang` everywhere; the first alpha's was `rocinante` (Linux, Homebrew, Scoop) or `roci` (FreeBSD, OpenBSD), and each release's notes say how to move from one to the other. To uninstall: `brew uninstall rocinante-lang`, `scoop uninstall rocinante-lang`, `apt remove rocinante-lang`, `dnf remove rocinante-lang`, `pacman -R rocinante-lang`, `pkg delete rocinante-lang` or `pkg_delete rocinante-lang`, Settings, Apps for the Windows installer, or delete `~/.local/share/rocinante` and `~/.local/bin/roci` (and `~/rocinante` if you do not want the examples).

## Building and contributing

You need git, the Odin release named in `ODIN_VERSION` and SDL3; [docs/building.md](docs/building.md) has the packages for every system and the commands for trying it. Then:

```
git config core.hooksPath tools/hooks   # once, after cloning
odin run build -- ci --fast             # what the pre-push hook runs
odin run cli -- run examples/garden     # a first sketch
```

Issues and pull requests are welcome here on GitHub, and everyone taking part is asked to follow the [code of conduct](CODE_OF_CONDUCT.md). Day-to-day development happens in a self-hosted GitLab and this repository is a mirror, so an accepted pull request may show as closed rather than merged; your commits keep your name. History is linear, commits are small with a message prefixed by the area they touch (`gfx: batch circles with instancing`), and the name is always lowercase. The design and the plan are in [CLAUDE.md](CLAUDE.md) and [docs/design.md](docs/design.md).

## Roadmap

Wanted, but not planned for the first stable release: a shader language of rocinante's own style, a web target, arm64 desktops other than Linux, and Intel Macs, 3D physics, training models inside rocinante, MIDI and the microphone on the phones, HE-AAC files, a sketch-writing skill and an MCP server for AI assistants, editor tools in the source (inline sliders, a frame scrubber), turtle export to plotters and embroidery, and translated keywords and messages.

## Versions

Calendar versioning, `YYYY.MINOR.MICRO`; releases before the first stable one carry their stage, `2026.1.0-alpha` being the first.

## License

[Zero-Clause BSD](LICENSE) (0BSD). Use it for anything, with or without credit.

## Credits

rocinante is designed and built by Fabrizio Poltronieri (sandbenders) [fabrizio@fabriziopoltronieri.com], with help from Claude, Anthropic's AI assistant.

[^expanse]: Four centuries later the name went to a ship. In _The Expanse_, the novel series by James S. A. Corey (the pen name of Daniel Abraham and Ty Franck) that began with _Leviathan Wakes_ in 2011, the Rocinante starts out as the _Tachi_, a Martian navy gunship. The survivors of the ice freighter _Canterbury_ take it over and rename it Rocinante, and it carries them through all nine novels and the television series (Syfy from 2015, then Amazon Prime Video). It is a small ship that keeps flying when it has no business doing so.
