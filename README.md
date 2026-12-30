<p align="center"><img src="docs/icon.png" width="160" alt="Notch icon"></p>
<h1 align="center">Notch</h1>
<p align="center"><b>Your Mac has a notch. Give it a job.</b><br>Music, sound for each app, calendar, calls, files, windows, teleprompter and timer, one hover away on every display.<br>Free, open source, no account, no trial.</p>
<p align="center">
  <a href="https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip"><b>⬇ Download for Mac</b></a>
  &nbsp;·&nbsp; <a href="docs/en/notch.mp4">Watch the video</a>
  &nbsp;·&nbsp; <b>English</b> &nbsp;·&nbsp; <a href="README.pt-PT.md">Português</a>
</p>
<p align="center"><a href="docs/en/notch.mp4"><img src="docs/en/notch.gif" width="820" alt="The Notch video: the notch changes song, picks where each app plays, joins a meeting, mutes the microphone, removes the background of a picture and arranges the windows"></a></p>

## Install

1. [Download Notch.zip](https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip) and double-click it to unzip.
2. Drag **Notch** to your **Applications** folder and open it.
3. macOS blocks it the first time, because the app is not signed with a paid Apple developer account.
   Close the warning, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   You only do this once per download.

Prefer to check the code first? [Build it yourself](#build-from-source): it takes one command, and macOS does not block it.

### Update

Download it again and replace the app, or do it all at once in Terminal:

```bash
pkill -x Notch; curl -L -o /tmp/Notch.zip https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip && ditto -x -k /tmp/Notch.zip /Applications && open /Applications/Notch.app
```

Your settings and files on the shelf stay as they were. So do the permissions you gave, when updating from 1.6.1 or later.

**Requirements:** macOS 14 or later, Apple Silicon or Intel. It has been tested on Apple Silicon with macOS 27; the Intel build has not been tested on a real Intel Mac.

## What it does

### Controls whatever is playing

Spotify, Music, a video in the browser. See the cover, play, pause, skip a few seconds, change track or drag the progress bar, without leaving what you are doing. Click the cover to open the app that is playing.

<img src="docs/en/music.jpg" alt="Music controls open in the notch">

Several apps playing at once? They show up together, in the closed notch and under the controls when it opens; the button next to the controls lists them all. Mute or change the volume of each one separately (macOS 14.2 or later). Each app can also play somewhere else, such as music on the speakers and a call on the headphones. Notch remembers both for the next time that app plays. You can also play or pause Spotify and Music at any time. macOS only lets other apps, such as browsers, be played or paused from here while they are the main source, usually the last one that started playing; otherwise the button opens the app. Chrome and Brave have no such limit: the first time you use their button, a short guide helps you turn on what is needed.

<img src="docs/en/sources.jpg" alt="Three apps playing, each with its own volume; the music plays in the living room">

### Shows your calendar

The whole month, with a dot for each calendar that has something on that day; pick a day to see its events. Ten minutes before an event, the closed notch starts counting down, and events with a Meet, Zoom, Teams or Webex link get a Join button. It uses the calendars you already have on your Mac, including iCloud, Google and Outlook, and only reads them. The month works without any permission.

<img src="docs/en/calendar.jpg" alt="The month and the events of the day, one of them with a Join button">

### Tells you when the microphone is on

When an app starts using a microphone, the closed notch shows it and for how long. Mute it with one click: the icon turns red and stays there until you turn it back on, even if you change microphone halfway. When the call ends, the microphone goes back to how it was. If the call is in your calendar, you also see its name and how long is left.

<img src="docs/en/microphone.jpg" alt="The microphone muted from the notch during a call">

### Keeps your files at hand

Drag files to the notch and it opens. Keep them there, or drop them straight on AirDrop. Later, drag them back out or send them by AirDrop, Messages or Mail. The shelf only remembers where files are: it never copies, moves or deletes them.

Right-click a file for the small jobs that usually need another app:

- **Pictures:** convert to JPG, PNG, HEIC or PDF, make smaller, remove the background, copy the text in them
- **PDF:** join several, with pictures too if you like, or copy the text, even from scanned pages
- **Anything:** compress to ZIP, copy the path, show in Finder

⌘-click picks several files, and a PDF follows the order you picked them in. The original never changes: the result is a new file next to it, ready to drag. Everything is done on your Mac.

<img src="docs/en/files.jpg" alt="Three pictures picked on the shelf, and the menu with Join in one PDF">

### Small tools, always there

A timer that keeps counting in the closed notch, volume, sound output, a switch to keep the display awake, and notices for the charger and low battery.

<img src="docs/en/tools.jpg" alt="Timer, volume and keep awake in the notch">

### Arranges your windows

Drag a window up to the notch and it opens with eight ways to divide the display: halves, thirds, quarters and more. Glass on the display shows where the window will go; drop it and it is there. Notch then suggests your other windows for the space that is left. Drag a window out and it gets its size back. Pick the layouts you want and the space between windows in the settings.

<img src="docs/en/windows.jpg" alt="The layouts in the notch, with the left half chosen">

### A teleprompter under the camera

Paste a text, or drop in a `.txt` or `.md` file, and it rolls up right below the camera, so you can read it while looking almost at the lens. Choose the speed, size and width. Hover to pause, swipe with two fingers to go back or forward. Or turn off the automatic scrolling and move the text yourself. If you share your whole screen, others may see the text: share just one window.

<img src="docs/en/prompter.jpg" alt="A text rolling up right under the camera">

### Hands you what has just arrived

Take a screenshot or finish a download, and the closed notch shows it for a few seconds. Open it and the file is there, ready to drag, send by AirDrop or keep on the shelf. The last five stay for an hour. The file never leaves its folder. This is off until you turn it on in the Files tab.

<img src="docs/en/recent.jpg" alt="The latest screenshot in the notch, ready to drag">

### Works on every display

Screens without a notch get a small pill at the top center, with everything the notch has. Choose which displays show it.

<img src="docs/en/screens.jpg" alt="A laptop and two external displays, each with Notch">

### Looks the way you like

Five themes, five backgrounds, including Liquid Glass (Apple's own on macOS 26, the closest there is before that), accent color, cover shape, bar style, sizes and corners. Open it on hover or on click, with your own delays, speed and bounce. Swipe with two fingers to switch tab or track. In English and Portuguese.

<img src="docs/en/themes.jpg" alt="The Glow, Cover, Disc and Plain themes">

Open the settings from the gear in the open notch, from the ♪ icon in the menu bar, or by opening Notch again.

## Privacy and permissions

Notch makes no network connections of its own and collects nothing. Settings and the file list stay on your Mac.

| macOS may ask for | Why | If you say no |
| --- | --- | --- |
| Control of Spotify or Music | Spotify ignores the system's seek command, and macOS only passes play and pause to the main source, so Notch uses AppleScript | Skipping and the progress bar do not work in Spotify, nor play and pause in the list of sources; everything else does |
| Control of Chrome or Brave | To play and pause their videos while another app is playing. Asked only when you first use their button. Notch then guides you to turn on View → Developer → Allow JavaScript from Apple Events in the browser. With that on, any app you allow to control the browser can read and change pages where you are signed in; Notch only touches video and audio | Browser videos can only be played or paused while the browser is the main source |
| System audio recording | macOS has no volume per app, so Notch silences the app and plays its sound again at the volume you chose. Asked only the first time you change the volume or output of one app; nothing is saved | The volume of each app cannot be changed; everything else works |
| Full access to your calendars | To show your events and tell you before they start. macOS has no read-only option; Notch never creates or changes events. Asked only when you click "Show my events" | The calendar shows the month without events or alerts |
| Accessibility | Move and resize the windows you drag to the notch, and read their titles to suggest them for the rest of the display. macOS uses the same permission for controlling the Mac; Notch uses it for nothing else. It only asks the first time you drop a window in the notch | Windows stay where you leave them; everything else works |
| Access to a folder | To show previews of files you left on the shelf, save there the files you create from them, and show new screenshots and downloads if you turn that on. Notch only looks at the names of what arrives | You see a generic icon, and no new files from that folder |

## Good to know

- **It relies on a private macOS API.** Since macOS 15.4, only Apple's own processes can read what is playing. Notch runs the system's `/usr/bin/perl` with a small helper that reads it. A macOS update could break this, and it rules out the App Store.
- macOS can also fill the display with a window dragged to the top. To leave only Notch, turn off "Drag windows to menu bar to fill screen" in System Settings → Desktop & Dock. Some windows have a fixed or smallest size and do not fill their zone.
- The volume notice does not replace the macOS volume indicator.
- Muting the microphone from the notch silences it on the Mac, in every app. The call app does not know about it, so the others still see you as unmuted; if you also mute in the app, you have to turn it on in both places. Notch never listens to the microphone.
- Previous/next and seeking depend on what each app or website supports.
- While an app has its own volume or output, macOS may show that Notch is recording system audio. At 100% and on the same output as the Mac, Notch does not touch the sound, and quitting it gives every app its normal volume back.
- To uninstall, quit Notch and move it to the Trash. If you turned on "Open at login", turn it off first.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not required.

```bash
git clone https://github.com/iM-lemoS/Notch.git && cd Notch && ./build.sh --install
```

The app from Releases is always signed with the same key, so macOS keeps its permissions when you update. That key is not in this repository: an app you build yourself has a new signature each time, and macOS asks again.

| Path | What it is |
| --- | --- |
| `Sources/main.swift` | App, windows, pointer and drag handling |
| `Sources/NotchView.swift` | The notch interface and its animations |
| `Sources/Shelf.swift`, `Sources/Tools.swift` | Files; timer, sound, battery and keep awake |
| `Sources/FileActions.swift`, `Sources/FileTools.swift` | What can be done with files; how each job is done |
| `Sources/Media.swift`, `Helper/NotchHelper.m` | Reading and controlling what is playing |
| `Sources/Mixer.swift`, `Sources/Browser.swift` | The apps that are playing and the volume of each one; videos in the browser |
| `Sources/Agenda.swift`, `Sources/CalendarPanel.swift` | Reading events and alerts; the calendar tab |
| `Sources/Microphone.swift` | Microphone in use, and muting it |
| `Sources/Arrivals.swift` | New screenshots and downloads |
| `Sources/Style.swift`, `Sources/Glass.swift` | The look of the windows; the glass |
| `Sources/Windows.swift`, `Sources/WindowPicker.swift` | Moving windows and following them while they are dragged; the layouts, on the notch and on the display |
| `Sources/Prompter.swift` | The teleprompter and the window for its text |
| `Sources/Guide.swift` | The guide for what macOS or the browser needs |
| `Sources/Settings.swift`, `Sources/Language.swift` | Settings; texts in both languages |

Contributions are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Notch is an independent project, not affiliated with Apple, Spotify or any other app mentioned here.

The icon was made with AI image generation for this project. The video, its music and its pictures were made with code, and show the app's interface drawn from its own measures; the songs, covers, events and files are invented.
