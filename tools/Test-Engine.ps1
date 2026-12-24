<#
    Engine test (not in the release): loads the C# engine from src\Mix-CD-USB-Builder.ps1 and checks the copy names,
    the numbering, the playlist and mix-file readers and writers, and the copy itself (with made-up files in a
    temporary folder, which is removed afterwards). Run it with:
        powershell -NoProfile -File .\tools\Test-Engine.ps1
    Prints PASS/FAIL lines and exits 1 if anything failed.
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$text = [IO.File]::ReadAllText((Join-Path $root 'src\Mix-CD-USB-Builder.ps1'))
$m = [regex]::Match($text, "\`$script:EngineSource = @'\r?\n(.*?)\r?\n'@", 'Singleline')
if (-not $m.Success) { throw 'The engine source was not found in the script.' }
Add-Type -TypeDefinition $m.Groups[1].Value -ReferencedAssemblies System.Web.Extensions, System.Xml

$script:Fails = 0
function Test-That([string]$What, [bool]$Ok, [string]$Detail = '') {
    if (-not $Ok) { $script:Fails++ }
    Write-Output ('{0}: {1}{2}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { "  ($Detail)" } else { '' }))
}
function New-Track([string]$Path, [string]$Artist, [string]$Title, [double]$Seconds = 200, [long]$Size = 1000) {
    $t = New-Object MixCd.Track
    $t.Path = $Path; $t.Artist = $Artist; $t.Title = $Title; $t.Seconds = $Seconds; $t.Size = $Size
    $t.Work()
    return $t
}

# --- Names ---
Test-That 'Clean: colon, slash, question mark, quotes' ([MixCd.Names]::Clean('AC/DC: Live? "Rock" <1>*') -eq "AC-DC - Live 'Rock' 1") ([MixCd.Names]::Clean('AC/DC: Live? "Rock" <1>*'))
Test-That 'Clean: trailing dots and spaces go' ([MixCd.Names]::Clean('Hello...  ') -eq 'Hello')
Test-That 'Clean: reserved name CON' ([MixCd.Names]::Clean('CON') -eq '_CON')
Test-That 'Clean: control characters' ([MixCd.Names]::Clean("A`tB") -eq 'A B')
Test-That 'Digits: 9 songs -> 2' ([MixCd.Names]::Digits(9) -eq 2)
Test-That 'Digits: 99 songs -> 2' ([MixCd.Names]::Digits(99) -eq 2)
Test-That 'Digits: 100 songs -> 3' ([MixCd.Names]::Digits(100) -eq 3)
Test-That 'Digits: 1000 songs -> 4' ([MixCd.Names]::Digits(1000) -eq 4)
$t = New-Track 'C:\Music\Neon Harbour\Glass City\03 - Glass City.MP3' 'Neon Harbour' 'Glass City (12" Mix)'
Test-That 'Copy name: artist-title' ([MixCd.Names]::CopyName('artist-title', 7, 3, $t) -eq "007 - Neon Harbour - Glass City (12' Mix).mp3") ([MixCd.Names]::CopyName('artist-title', 7, 3, $t))
Test-That 'Copy name: title' ([MixCd.Names]::CopyName('title', 7, 2, $t) -eq "07 - Glass City (12' Mix).mp3")
Test-That 'Copy name: original, old number left off' ([MixCd.Names]::CopyName('original', 1, 2, $t) -eq '01 - Glass City.mp3') ([MixCd.Names]::CopyName('original', 1, 2, $t))
$noArtist = New-Track 'C:\x\Song.flac' '' 'Lonely Tune'
Test-That 'Copy name: no artist -> number and title' ([MixCd.Names]::CopyName('artist-title', 2, 2, $noArtist) -eq '02 - Lonely Tune.flac') ([MixCd.Names]::CopyName('artist-title', 2, 2, $noArtist))
$long = New-Track 'C:\x\a.mp3' 'Band' ('x' * 300)
Test-That 'Copy name: long names cut to fit' (([MixCd.Names]::CopyName('title', 1, 2, $long)).Length -le 160)
$fromName = New-Track 'C:\x\05 - Sun Parade - Morning Tide.ogg' '' ''
Test-That 'No tags: artist and title from "05 - Artist - Title"' ($fromName.Artist -eq 'Sun Parade' -and $fromName.Title -eq 'Morning Tide') "$($fromName.Artist)|$($fromName.Title)"

# --- Numbering ---
$list = New-Object 'System.Collections.ObjectModel.ObservableCollection[MixCd.MixItem]'
1..12 | ForEach-Object { $list.Add((New-Object MixCd.MixItem (New-Track "C:\m\$_.mp3" 'Band' "Song $_"))) }
[MixCd.Names]::Assign($list, 'artist-title')
Test-That 'Assign: 12 songs numbered 01..12' ($list[0].Number -eq '01' -and $list[11].Number -eq '12' -and $list[11].CopyName -eq '12 - Band - Song 12.mp3') "$($list[0].Number) $($list[11].CopyName)"
$list.Move(11, 0); [MixCd.Names]::Assign($list, 'artist-title')
Test-That 'Assign after a move: the moved song is 01' ($list[0].CopyName -eq '01 - Band - Song 12.mp3') $list[0].CopyName
1..95 | ForEach-Object { $list.Add((New-Object MixCd.MixItem (New-Track "C:\m\x$_.mp3" 'Band' "Extra $_"))) }
[MixCd.Names]::Assign($list, 'title')
Test-That 'Assign: 107 songs get three digits' ($list[0].Number -eq '001' -and $list[106].Number -eq '107') "$($list[0].Number) $($list[106].Number)"

# --- Text ---
Test-That 'Clock 0:00 for nothing' ([MixCd.Text]::Clock0(0) -eq '0:00')
Test-That 'Clock over an hour' ([MixCd.Text]::Clock(3725) -eq '1:02:05')
Test-That 'Size in GB' ([MixCd.Text]::Size(1288490188) -match '^1[.,]2 GB$') ([MixCd.Text]::Size(1288490188))
$e = [string][char]0xE9; $a = [string][char]0xE0
Test-That 'Search folds accents and &' ((New-Track 'C:\a.mp3' ("Beyonc$e & Co") ("D$($e)j$a Vu")).Matches([string[]]@('beyonce', 'and', 'deja')))

# --- Playlists and the copy, in a temporary folder ---
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('McbEngineTest-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp, "$tmp\Music\Sub", "$tmp\Lists" | Out-Null
try {
    $a = Join-Path $tmp 'Music\Alpha.mp3'; $b = Join-Path $tmp 'Music\Sub\Beta Song.m4a'; $c = Join-Path $tmp 'Music\Gamma.wma'
    [IO.File]::WriteAllBytes($a, (New-Object byte[] 300000)); [IO.File]::WriteAllBytes($b, (New-Object byte[] 200000)); [IO.File]::WriteAllBytes($c, (New-Object byte[] 100000))
    $enc = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText("$tmp\Lists\rel.m3u8", "#EXTM3U`r`n#PLAYLIST:Road Trip`r`n#EXTINF:200,X - Y`r`n..\Music\Alpha.mp3`r`n`r`n..\Music\Sub\Beta Song.m4a`r`nhttp://radio.example/stream`r`nfile:///$($c.Replace('\','/').Replace(' ','%20'))`r`n", $enc)
    $name = ''
    $r = [MixCd.Playlists]::Read("$tmp\Lists\rel.m3u8", [ref]$name)
    Test-That 'M3U8: relative paths, file:/// and web addresses' ($r.Count -eq 3 -and $r[0] -eq $a -and $r[1] -eq $b -and $r[2] -eq $c -and $name -eq 'Road Trip') "$($r.Count): $($r -join ' | ') name=$name"
    [IO.File]::WriteAllText("$tmp\Lists\old.m3u", "$a`r`n", [Text.Encoding]::Default)
    $r = [MixCd.Playlists]::Read("$tmp\Lists\old.m3u", [ref]$name)
    Test-That 'M3U: full path, ANSI' ($r.Count -eq 1 -and $r[0] -eq $a)
    [IO.File]::WriteAllText("$tmp\Lists\list.pls", "[playlist]`r`nFile1=..\Music\Alpha.mp3`r`nTitle1=A`r`nFile2=$b`r`nNumberOfEntries=2`r`n", $enc)
    $r = [MixCd.Playlists]::Read("$tmp\Lists\list.pls", [ref]$name)
    Test-That 'PLS: two files' ($r.Count -eq 2 -and $r[0] -eq $a -and $r[1] -eq $b) ($r -join ' | ')
    [IO.File]::WriteAllText("$tmp\Lists\list.wpl", "<?wpl version=`"1.0`"?><smil><head><title>Party</title></head><body><seq><media src=`"..\Music\Sub\Beta Song.m4a`"/><media src=`"$c`"/></seq></body></smil>", $enc)
    $r = [MixCd.Playlists]::Read("$tmp\Lists\list.wpl", [ref]$name)
    Test-That 'WPL: two files and the title' ($r.Count -eq 2 -and $r[0] -eq $b -and $r[1] -eq $c -and $name -eq 'Party') "$($r -join ' | ') name=$name"

    $mix = New-Object 'System.Collections.ObjectModel.ObservableCollection[MixCd.MixItem]'
    foreach ($p in $a, $b, $c) { $mix.Add((New-Object MixCd.MixItem ([MixCd.Tags]::Read((New-Object IO.FileInfo $p))))) }
    [MixCd.Names]::Assign($mix, 'artist-title')
    [IO.File]::WriteAllText("$tmp\Lists\mine.json", [MixCd.Playlists]::MixJson($mix, 'My "best" mix'), $enc)
    $r = [MixCd.Playlists]::Read("$tmp\Lists\mine.json", [ref]$name)
    Test-That 'Mix file: saved and read back' ($r.Count -eq 3 -and $r[2] -eq $c -and $name -eq 'My "best" mix') "$($r.Count) name=$name"
    $m3u = [MixCd.Playlists]::M3u8($mix, 'Road Trip', $true)
    Test-That 'M3U8 written with copy names' ($m3u.StartsWith("#EXTM3U`r`n#PLAYLIST:Road Trip") -and $m3u.Contains("`r`n01 - Alpha.mp3`r`n") -and $m3u.Contains('03 - Gamma.wma')) ($m3u -replace "`r`n", ' / ')

    # The copy: in order, then a replace, then a stopped copy that leaves no part file.
    $dest = Join-Path $tmp 'Stick\Road Trip'
    $job = New-Object MixCd.CopyJob
    $job.Folder = $dest
    foreach ($it in $mix) { $job.Add($it.Track.Path, (Join-Path $dest $it.CopyName), $false) }
    $job.PlaylistPath = Join-Path $dest 'Road Trip.m3u8'; $job.PlaylistText = $m3u
    $job.Run()
    $got = @(Get-ChildItem -LiteralPath $dest | Sort-Object Name | ForEach-Object Name)
    Test-That 'Copy: three songs and the playlist' ($job.Copied -eq 3 -and ($got -join '|') -eq '01 - Alpha.mp3|02 - Beta Song.m4a|03 - Gamma.wma|Road Trip.m3u8') ($got -join '|')
    Test-That 'Copy: sizes match' ((Get-Item -LiteralPath (Join-Path $dest '01 - Alpha.mp3')).Length -eq 300000)
    Test-That 'Copy: bytes counted' ($job.DoneBytes -eq 600000) "$($job.DoneBytes)"
    $job2 = New-Object MixCd.CopyJob
    $job2.Folder = $dest
    $job2.Add($b, (Join-Path $dest '01 - Alpha.mp3'), $false)   # replace
    $job2.Add($a, (Join-Path $dest '02 - Beta Song.m4a'), $true) # skip (kept)
    $job2.Run()
    Test-That 'Copy: Replace and Skip' ($job2.Copied -eq 1 -and $job2.Skipped -eq 1 -and (Get-Item -LiteralPath (Join-Path $dest '01 - Alpha.mp3')).Length -eq 200000 -and (Get-Item -LiteralPath (Join-Path $dest '02 - Beta Song.m4a')).Length -eq 200000) "$($job2.Copied)/$($job2.Skipped)"
    $job3 = New-Object MixCd.CopyJob
    $job3.Folder = Join-Path $tmp 'Stick\Stopped'
    $job3.Add($a, (Join-Path $job3.Folder '01 - A.mp3'), $false)
    $job3.Cancel = $true
    $job3.Run()
    Test-That 'Copy: stopped before starting leaves nothing' (@(Get-ChildItem -LiteralPath $job3.Folder).Count -eq 0 -and $job3.Copied -eq 0)
    $job4 = New-Object MixCd.CopyJob
    $job4.Folder = Join-Path $tmp 'Stick\Missing'
    $job4.Add((Join-Path $tmp 'nope.mp3'), (Join-Path $job4.Folder '01 - Nope.mp3'), $false)
    $job4.Add($a, (Join-Path $job4.Folder '02 - A.mp3'), $false)
    $job4.Run()
    Test-That 'Copy: a file that fails is reported, the rest still copy' ($job4.Failed.Count -eq 1 -and $job4.Copied -eq 1 -and -not (Test-Path -LiteralPath (Join-Path $job4.Folder ('01 - Nope.mp3' + [MixCd.CopyJob]::PartEnding)))) ($job4.Failed -join '; ')
    $files = New-Object 'Collections.Generic.List[IO.FileInfo]'
    [MixCd.ScanJob]::Walk((Join-Path $tmp 'Music'), $files, [Func[bool]] { $false })
    Test-That 'Walk finds music in folders inside folders' ($files.Count -eq 3)
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output ("DONE: {0} failed" -f $script:Fails)
if ($script:Fails) { exit 1 }
