<p align="center"><img src="docs/icon.png" width="160" alt="Notch icon"></p>
<h1 align="center">Notch</h1>
<p align="center"><b>Your Mac has a notch. Give it a job.</b><br>Music controls, a file shelf with AirDrop, a timer and more, one hover away on every display.<br>Free, open source, no account, no trial.</p>
<p align="center">
  <a href="https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip"><b>⬇ Download for Mac</b></a>
  &nbsp;·&nbsp; <a href="docs/en/notch.mp4">Watch the video</a>
  &nbsp;·&nbsp; <b>English</b> &nbsp;·&nbsp; <a href="README.pt-PT.md">Português</a>
</p>
<p align="center"><a href="docs/en/notch.mp4"><img src="docs/en/notch.gif" width="820" alt="The Notch video: the notch opens to show music controls, a file shelf, a timer and themes"></a></p>

## Install

1. [Download Notch.zip](https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip) and double-click it to unzip.
2. Drag **Notch** to your **Applications** folder and open it.
3. macOS blocks it the first time, because the app is not signed with a paid Apple developer account.
   Close the warning, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   You only do this once per download.

Prefer to check the code first? [Build it yourself](#build-from-source): it takes one command, and macOS does not block it.

**Requirements:** macOS 14 or later, Apple Silicon or Intel. It has been tested on Apple Silicon with macOS 27; the Intel build has not been tested on a real Intel Mac.

## What it does

### Controls whatever is playing

Spotify, Music, a video in the browser. See the cover, play, pause, skip a few seconds, change track or drag the progress bar, without leaving what you are doing. Click the cover to open the app that is playing.

<img src="docs/en/music.jpg" alt="Music controls open in the notch">

### Keeps your files at hand

Drag files to the notch and it opens. Keep them there, or drop them straight on AirDrop. Later, drag them back out or send them by AirDrop, Messages or Mail. The shelf only remembers where files are: it never copies, moves or deletes them.

<img src="docs/en/files.jpg" alt="Four files on the shelf, next to AirDrop, Messages and Mail buttons">

### Small tools, always there

A timer that keeps counting in the closed notch, volume, sound output, a switch to keep the display awake, and notices for the charger and low battery.

<img src="docs/en/tools.jpg" alt="Timer, volume and keep awake in the notch">

### Works on every display

Screens without a notch get a small pill at the top center, with everything the notch has. Choose which displays show it.

<img src="docs/en/screens.jpg" alt="A laptop and two external displays, each with Notch">

### Looks the way you like

Four themes, four backgrounds, accent color, cover shape, bar style, sizes and corners. Open it on hover or on click, with your own delays, speed and bounce. Swipe with two fingers to switch tab or track. In English and Portuguese.

<img src="docs/en/themes.jpg" alt="The Cover, Disc, Plain and Glow themes">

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

The icon and the pictures in the video and screenshots were made with AI image generation for this project; the songs, covers and files shown are invented.
