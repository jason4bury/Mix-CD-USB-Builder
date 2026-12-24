<#
.SYNOPSIS
    Makes made-up test music for Mix CD & USB Builder (not part of the release).

.DESCRIPTION
    Uses FFmpeg to write short, quiet, low-quality files with made-up artists, titles and albums in
    <Root>\Music (MP3, M4A, FLAC, WMA, WAV and OGG, one with no tags), a playlist in <Root>\Lists, an empty
    <Root>\Stick folder that the start test uses as a pretend USB stick, and <Root>\Data\settings.json
    pointing at the music folder, for the start test:
        .\tools\New-TestData.ps1 -Root "$env:TEMP\McbTest"
        .\tools\Test-Start.ps1 -Root "$env:TEMP\McbTest"

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root)

$ErrorActionPreference = 'Stop'
$ffmpeg = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
if (-not $ffmpeg) { throw 'FFmpeg is needed to make the test files (winget install Gyan.FFmpeg).' }
if (Test-Path -LiteralPath $Root) { Remove-Item -LiteralPath $Root -Recurse -Force }
$music = Join-Path $Root 'Music'
New-Item -ItemType Directory -Path $music, (Join-Path $Root 'Data'), (Join-Path $Root 'Stick'), (Join-Path $Root 'Lists') -Force | Out-Null

# Artist, album, title, seconds, extension. All made up.
$songs = @(
    @('Neon Harbour', 'Glass City', 'Glass City', 215, 'mp3'),
    @('Neon Harbour', 'Glass City', 'Harbour Lights', 241, 'mp3'),
    @('Neon Harbour', 'Glass City', 'Night Ferry: Part 2', 198, 'flac'),
    @('Velvet Static', 'Paper Moons', 'Paper Moons', 228, 'm4a'),
    @('Velvet Static', 'Paper Moons', 'Slow Signal', 262, 'mp3'),
    @('Sun Parade', 'Morning Tide', 'Morning Tide', 204, 'ogg'),
    @('Sun Parade', 'Morning Tide', 'Coast Road', 187, 'mp3'),
    @('Kite Theory', 'Wire Garden', 'Wire Garden', 233, 'wav'),
    @('Kite Theory', 'Wire Garden', 'Copper Sky', 251, 'wma'),
    @('Coral Avenue', 'Club Lagoon', 'Club Lagoon', 212, 'mp3'),
    @('Coral Avenue', 'Club Lagoon', 'Radio Waves', 236, 'mp3'),
    @('Silver Pylon', 'Echo Rooms', 'Echo Rooms', 190, 'mp3'),
    @('Silver Pylon', 'Echo Rooms', 'Holding Pattern?', 222, 'mp3'),
    @('The Lantern Club', 'Small Hours', 'Small Hours', 245, 'mp3')
)
$n = 0
foreach ($s in $songs) {
    $n++
    $dir = Join-Path $music (Join-Path $s[0] $s[1])
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $file = Join-Path $dir (('{0:00} {1}.{2}' -f $n, ($s[2] -replace '[:?]', ''), $s[4]))
    $codec = switch ($s[4]) {
        'mp3' { @('-c:a', 'libmp3lame', '-b:a', '32k', '-ar', '44100') } 'flac' { @('-c:a', 'flac') } 'm4a' { @('-c:a', 'aac', '-b:a', '16k') }
        'wav' { @('-c:a', 'pcm_u8', '-ar', '11025') } 'ogg' { @('-c:a', 'libvorbis', '-q:a', '0') } 'wma' { @('-c:a', 'wmav2', '-b:a', '32k') }
    }
    $meta = @('-metadata', "title=$($s[2])", '-metadata', "artist=$($s[0])", '-metadata', "album=$($s[1])")
    if ($s[4] -eq 'mp3') { $meta += @('-id3v2_version', '3') }
    $ffArgs = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "sine=frequency=$((200 + 20 * $n)):duration=$($s[3]):sample_rate=44100", '-af', 'volume=0.05', '-ac', '1') + $codec + $meta + @($file)
    & $ffmpeg @ffArgs
    if ($LASTEXITCODE) { throw "FFmpeg failed on $file" }
}
# One file with no tags: everything comes from its name.
$untagged = Join-Path $music 'Glass Choir - Silver Line.mp3'
& $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'sine=frequency=330:duration=207:sample_rate=44100' -af 'volume=0.05' -ac 1 -c:a libmp3lame -b:a 32k -ar 44100 -map_metadata -1 -write_xing 1 $untagged
if ($LASTEXITCODE) { throw 'FFmpeg failed on the untagged file' }

# A playlist from "another program": relative paths, one song that isn't there.
$list = "#EXTM3U`r`n#EXTINF:204,Sun Parade - Morning Tide`r`n..\Music\Sun Parade\Morning Tide\06 Morning Tide.ogg`r`n..\Music\Kite Theory\Wire Garden\09 Copper Sky.wma`r`n..\Music\Gone Away\Lost Song.mp3`r`n"
[IO.File]::WriteAllText((Join-Path $Root 'Lists\Sunday.m3u8'), $list, (New-Object Text.UTF8Encoding($false)))

$settings = [pscustomobject]@{ Look = 'System'; Folders = @($music); Pattern = 'artist-title'; OwnFolder = $true; Playlist = $true; Target = ''; LastFolder = ''; MixDir = ''; LastScan = ''; Window = '' }
ConvertTo-Json $settings | Set-Content -LiteralPath (Join-Path $Root 'Data\settings.json') -Encoding UTF8
Write-Output "$($songs.Count + 1) made-up music files in $music; settings in $Root\Data"
