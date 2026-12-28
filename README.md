<p align="center"><img src="docs/icon.png" width="128" alt="Notch icon"></p>
<h1 align="center">Notch</h1>
<p align="center">Media controls, a file shelf and small tools in your Mac's notch.<br>Free, open source, no account, no trial.</p>
<p align="center">
  <a href="https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip"><b>⬇ Download Notch.zip</b></a>
  &nbsp;·&nbsp; <b>English</b> &nbsp;·&nbsp; <a href="README.pt-PT.md">Português</a>
</p>

Works on every display. Screens without a notch get a small pill at the top center.

## Install

1. [Download Notch.zip](https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip) and double-click it to unzip.
2. Drag **Notch** to your **Applications** folder and open it.
3. macOS blocks it the first time, because the app is not signed with a paid Apple developer account.
   Close the warning, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   You only do this once per download.

Prefer to check the code first? [Build it yourself](#build-from-source): it takes one command, and macOS does not block it.

**Requirements:** macOS 14 or later, Apple Silicon or Intel. It has been tested on Apple Silicon with macOS 27; the Intel build has not been tested on a real Intel Mac.

## Features

**Music and video**
- Shows and controls whatever is playing: Spotify, Music, videos in the browser and more.
- Play/pause, previous/next, skip 5, 10, 15 or 30 seconds, and a draggable progress bar.
- Click the cover to open the app that is playing.

**Files**
- Drag files to the notch to keep them at hand, or drop them straight on AirDrop.
- Drag them back out, open them, or send them by AirDrop, Messages or Mail.
- The shelf only remembers where files are. It never copies, moves or deletes them.

**Tools**
- Timer, with the countdown visible in the closed notch.
- Volume and sound output.
- Keep the display awake.
- Notices for the charger and low battery and, if you want, volume.

**Make it yours**
- Four themes, four backgrounds, accent color, cover shape, bar style, sizes and corners.
- Open on hover or on click, with your own delays, animation speed and bounce.
- Two-finger swipe to switch tab or track.
- Choose the displays, and hide what you do not use.
- English and Portuguese.

Open the settings from the gear in the open notch, from the ♪ icon in the menu bar, or by opening Notch again.

## Privacy and permissions

Notch makes no network connections of its own and collects nothing. Settings and the file list stay on your Mac.

| macOS may ask for | Why | If you say no |
| --- | --- | --- |
| Control of Spotify | Spotify ignores the system's seek command, so Notch uses AppleScript for it | Skipping and the progress bar do not work in Spotify; everything else does |
| Access to a folder | To show previews of files you left on the shelf | You see a generic icon |

## Good to know

- **It relies on a private macOS API.** Since macOS 15.4, only Apple's own processes can read what is playing. Notch runs the system's `/usr/bin/perl` with a small helper that reads it. A macOS update could break this, and it rules out the App Store.
- The volume notice does not replace the macOS volume indicator.
- Previous/next and seeking depend on what each app or website supports.
- To uninstall, quit Notch and move it to the Trash. If you turned on "Open at login", turn it off first.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not required.

```bash
git clone https://github.com/iM-lemoS/Notch.git && cd Notch && ./build.sh --install
```

| Path | What it is |
| --- | --- |
| `Sources/main.swift` | App, windows, pointer and drag handling |
| `Sources/NotchView.swift` | The notch interface and its animations |
| `Sources/Shelf.swift`, `Sources/Tools.swift` | Files; timer, sound, battery and keep awake |
| `Sources/Media.swift`, `Helper/NotchHelper.m` | Reading and controlling what is playing |
| `Sources/Settings.swift`, `Sources/Language.swift` | Settings; texts in both languages |

Contributions are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Notch is an independent project, not affiliated with Apple, Spotify or any other app mentioned here.
