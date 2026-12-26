<p align="center">
  <img src="assets/Mix-CD-USB-Builder.png" alt="Mix CD & USB Builder icon" width="128">
</p>

# Mix CD & USB Builder

Put songs in the order you want, number them, and copy them to a USB stick or a folder, ready for the car.

![Version](https://img.shields.io/badge/version-v1.02-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Mix-CD-USB-Builder)

## ✨ Features

Mix CD & USB Builder is a PowerShell/WPF app for Windows. Many car stereos and old players play the files on a stick in name order, not in the order you meant. This tool puts a number at the start of every file name (01, 02, 03 ...), so the mix plays the way you built it. Your own music files are only read, never changed.

- **Your music**: add the folders your music is in. Every MP3, M4A, FLAC, WMA, WAV and OGG file in them (and in the folders inside them) is listed by title, artist, album and length, read from the tags. Files with no tags use their "Artist - Title" file names. What was read is kept, so the next start is quick.
- **Search** (with Clear) across title, artist, album and file name. Pick several songs at once, then **Add to mix**, double-click, or drag them across. Songs can also be dragged in straight from File Explorer.
- **Your mix (in order)**: every song shows its number, title, artist and length. **Up**, **Down**, **Remove**, **Clear mix**, **Shuffle** and **Undo**, or drag songs to a new place. The mix is kept when you close the app.
- **How full it is**: the bar follows where you're copying to. With a USB stick it shows the mix against the stick's free space ("1.2 GB of 14.2 GB free", or "won't fit, 300 MB too big"); with a folder, against that folder's drive. A small line underneath says whether it would fit on an 80-minute audio CD and on a 700 MB MP3 CD.
- **Copy names**: `01 - Artist - Title`, `01 - Title`, or the song's own file name with the number in front. Two digits up to 99 songs, three after that. Characters Windows won't allow in file names (such as `?` and `:`) are swapped for safe ones.
- **Copy to**: a list of the USB sticks plugged in (with their free space), or **A folder...** with Windows' own folder picker. It warns if the mix won't fit, can put the songs in their own folder named after the mix, and shows a progress bar with **Cancel**. Nothing is overwritten or deleted without asking first, and a half-copied file is never left behind. **Eject** when it's done.
- **A playlist on the stick** (on by default): a `.m3u8` file in the copy folder, listing the songs in order, for players that read playlists.
- **Save mix** and **Open mix** (`.json` or `.m3u8`), and **Import playlist** from `.m3u`, `.m3u8`, `.pls` and `.wpl` files. Songs that can't be found are marked.
- **Play** a song to hear it first with the Play button (it never plays by itself).
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About. It remembers the window's size and place.

## 🖼️ Screenshots

![Mix CD & USB Builder with a mix ready to copy](docs/screenshots/main-window.png)

![The same mix, dark, after copying to a USB stick](docs/screenshots/copied-dark.png)

*The artists, songs and albums in the screenshots are made up.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Tags are read by Windows itself: MP3, M4A, WMA, WAV, and FLAC on Windows 10 or later. OGG files are read by the app.

## 📦 Installation

1. Download `Mix-CD-USB-Builder-v1.02.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Mix CD & USB Builder.cmd** in the unzipped folder. It makes a **Mix CD & USB Builder** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Mix CD & USB Builder.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Mix CD & USB Builder v<version>\`, zips that folder as `..\Builds\Mix-CD-USB-Builder-v<version>.zip` for the GitHub release (build.json's `Slug` names the zip), refreshes `..\Builds\Mix CD & USB Builder.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon in the app's colour, `tools\Test-Engine.ps1` tests the naming, playlists and copying, `tools\New-TestData.ps1` makes made-up test music (needs FFmpeg) and `tools\Test-Start.ps1` is the start test with a pretend USB stick (see the notes at its top); none of them is part of the release.

## 🚀 Usage

1. Start Mix CD & USB Builder (the shortcut, the Start menu, or **Mix CD & USB Builder.cmd**).
2. Click **Music folders...**, then **Add folder...** for each folder your music is in.
3. Find songs with the search box and add them to **Your mix**: Add to mix, double-click or drag.
4. Put them in order with Up and Down or by dragging. Watch the bar to see how full the stick will be.
5. Pick your stick (or **A folder...**) in **Copy to:**, then click **Copy N songs**.
6. Click **Eject** when it says it's done, and take the stick to the car.

## ⚙️ Configuration

**Settings** has the look (Light, Dark or the same as Windows), how the copies are named (with an example) and **Forget what was read** (your music is read again). Settings stays open after Save. Music folders are set with **Music folders...**; "Put the mix in its own folder" and "Add a playlist" are ticks beside **Copy to:** and are remembered.

It starts blank: no music folder until you pick one.

**Where settings live:** your settings and the mix you're working on are in `%APPDATA%\Mix CD & USB Builder\` (`settings.json`, `current-mix.json`). What was read from your music is a cache in `%LOCALAPPDATA%\Mix CD & USB Builder\` (`music-cache.txt`), made again if you delete it. They stay on your PC and are never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch them.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
