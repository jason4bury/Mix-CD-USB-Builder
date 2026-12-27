# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.03] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Making a mix, Copying and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.02] - 2026-12-26

### Changed
- Behind the scenes only: notes in the code now explain each place where the app ignores a problem on purpose (for example when it can't read the Windows light or dark setting, it simply uses the light look). Nothing works differently.
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: Add a playlist (.m3u8), the Mix file button, Save mix (Ctrl+S), Open mix (Ctrl+O) and Import playlist (add to the end).

## [1.00] - 2026-12-24
First release.

### Added
- Your music: Music folders (Add folder with Windows' own folder picker, Remove folder) and a background scan of every MP3, M4A, FLAC, WMA, WAV and OGG file, with the title, artist, album and length read by Windows' own tag reader (OGG and WAV INFO tags by the app's own readers). Untagged files use "Artist - Title" file names. What was read is cached, so later starts are quick.
- Search with Clear (Esc), multi-select, Add to mix (button, Enter, double-click or drag) and drag-drop from File Explorer. Songs already in the mix are marked.
- Your mix (in order): number chip, title, artist and length; Up, Down (Ctrl+Up/Down), Remove (Delete), Clear mix, Shuffle, Undo (Ctrl+Z) and drag to reorder; songs that can't be found are marked. The mix is kept between runs.
- A fill bar that follows Copy to: the mix against a USB stick's free space or a folder's drive ("won't fit, 300 MB too big"), or against an 80-minute audio CD when nothing is picked, with a line saying whether it fits an audio CD (80 min) and an MP3 CD (700 MB).
- Copy names: 01 - Artist - Title, 01 - Title, or the song's own file name with the number in front (an old track number left off); two digits up to 99 songs, then three; characters Windows won't allow are swapped for safe ones.
- Copy to: USB sticks with their free space, or A folder...; an own folder named after the mix; a .m3u8 playlist beside the songs (on by default); a warning when it won't fit; Copy N songs with a progress bar and Cancel; never overwrites or deletes without asking, and never leaves a half-copied file; Open folder and Eject when done.
- Save mix and Open mix (.json or .m3u8), and Import playlist (.m3u, .m3u8, .pls, .wpl).
- Play to preview a song (only when clicked).
- Ultramarine colour (#1E40AF), Light / Dark / Follow Windows look, slim scroll bars, a solid multi-size taskbar icon (a CD and a USB stick), "Mix CD & USB Builder v1.00" in the title bar, the app's own message boxes, Help (F1), About, Settings that stay open after Save, and a window that remembers its size and place.
- Settings and the current mix in %APPDATA%\Mix CD & USB Builder; the scan cache in %LOCALAPPDATA%\Mix CD & USB Builder. Starts blank: no music folder until you pick one.
