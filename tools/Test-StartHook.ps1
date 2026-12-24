<#
    Start test hook (not in the release). tools\Test-Start.ps1 runs the app with MCB_SELFTEST pointing here; the app
    dot-sources it just before its window shows. It scans the made-up music, builds a mix, moves, removes, undoes and
    shuffles songs, checks the bar against an audio CD and against a pretend USB stick, copies the mix (then copies it
    again to check Replace/Skip), imports a playlist, saves and opens a mix, opens every window and saves pictures of
    them to the data folder, logs what happened (TEST lines in the log), then closes.
#>
$script:TestStep = 0
$script:TestFails = 0
$env:MCB_AUTO_ANSWER = 'yes'
function Save-TestShot([string]$Name, $Visual = $script:Window) {
    if ($Visual -is [Windows.Window]) { $Visual = [Windows.Media.VisualTreeHelper]::GetChild($Visual, 0) }
    $Visual.UpdateLayout()
    $w = [int]$Visual.ActualWidth; $h = [int]$Visual.ActualHeight
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Visual)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $script:DataDir $Name)); $enc.Save($fs); $fs.Close()
    Write-AppLog "TEST picture saved: $Name"
}
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    $script:TestFails += [int](-not $Ok)
    Write-AppLog ("TEST {0}: {1}{2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { " ($Detail)" } else { '' }))
}
function Show-TestDialog([scriptblock]$Open, [string]$Name) {
    $script:TestShotName = $Name
    $dt = New-Object Windows.Threading.DispatcherTimer
    $dt.Interval = [TimeSpan]::FromMilliseconds(1200)
    $dt.Add_Tick({
            $this.Stop()
            try {
                $w = @($script:Window.OwnedWindows)[-1]
                Save-TestShot $script:TestShotName $w
                Test-Check "Window opens: $script:TestShotName" $true $w.Title
                $w.Close()
            } catch { Test-Check "Window opens: $script:TestShotName" $false $_.Exception.Message }
        })
    $dt.Start()
    try { & $Open } catch { Test-Check "Window opens: $Name" $false $_.Exception.Message }
}
function Find-Song([string]$Title) { return $script:Library.Tracks | Where-Object { $_.Title -eq $Title } | Select-Object -First 1 }
function Select-Songs([string[]]$Titles) {
    $g = $script:UI.GridLib
    $g.SelectedItems.Clear()
    foreach ($t in $Titles) { $x = @($g.Items | Where-Object { $_.Title -eq $t })[0]; if ($x) { [void]$g.SelectedItems.Add($x) } }
}
function Get-Order { return (@($script:Mix) | ForEach-Object { $_.Track.Title }) -join '|' }
function Select-Target([string]$Kind) {
    foreach ($i in $script:UI.CmbTarget.Items) { if ($i.Tag -and $i.Tag.Kind -eq $Kind -and ($Kind -ne 'drive' -or $i.Tag.Drive.Fake)) { $script:UI.CmbTarget.SelectedItem = $i; return $true } }
    return $false
}

$script:Window.Add_ContentRendered({
        Test-Check 'Title bar shows the version' ($script:Window.Title -eq "$script:AppName v$script:AppVersion") $script:Window.Title
        Test-Check 'Window icon has every size' ($script:Window.Icon -and $script:Window.Icon.Decoder.Frames.Count -ge 8) "$($script:Window.Icon.Decoder.Frames.Count) frames"
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(400)
        $t.Add_Tick({
                $script:TestStep++
                try {
                    $ui = $script:UI
                    switch ($script:TestStep) {
                        2 {
                            Test-Check 'Starts with the Scan my music panel' ($ui.PanelWelcome.Visibility -eq 'Visible' -and $ui.BtnWelcome.Tag -eq 'scan') $ui.TxtWelcome.Text
                            Test-Check 'Mix starts empty' ($script:Mix.Count -eq 0 -and $ui.PanelMixEmpty.Visibility -eq 'Visible') ''
                            Test-Check 'Copy is off with nothing to copy' (-not $ui.BtnCopy.IsEnabled) ''
                            Test-Check 'Only the pretend stick is listed (no real drives in tests)' (@($ui.CmbTarget.Items | Where-Object { $_.Tag -and $_.Tag.Kind -eq 'drive' }).Count -eq 1 -and @($ui.CmbTarget.Items | Where-Object { $_.Tag -and $_.Tag.Kind -eq 'drive' -and -not $_.Tag.Drive.Fake }).Count -eq 0) (@($ui.CmbTarget.Items | ForEach-Object { $_.Content }) -join ' / ')
                            Save-TestShot 'shot-start.png'
                            Start-Scan
                        }
                        { $_ -ge 3 -and $_ -lt 80 -and $script:ScanJob } { $script:TestStep = 3; return }
                        4 {
                            Test-Check 'Scan found 15 songs' ($script:Library.Tracks.Count -eq 15) "$($script:Library.Tracks.Count)"
                            foreach ($k in @(@('mp3', 'Glass City', 215), @('m4a', 'Paper Moons', 228), @('flac', 'Night Ferry: Part 2', 198), @('ogg', 'Morning Tide', 204), @('wma', 'Copper Sky', 251), @('wav', 'Wire Garden', 233))) {
                                $s = $script:Library.Tracks | Where-Object { $_.Path -like "*.$($k[0])" -and $_.Title -eq $k[1] }
                                Test-Check "$($k[0].ToUpper()) tags and length read" ($s -and $s.FromTags -and [Math]::Abs($s.Seconds - $k[2]) -lt 10) "$(if ($s) { "$($s.Title) $($s.Artist) $($s.Seconds)" } else { 'not found' })"
                            }
                            $u = Find-Song 'Silver Line'
                            Test-Check 'Untagged file named Artist - Title' ($u -and $u.Artist -eq 'Glass Choir' -and -not $u.FromTags) "$($u.Artist)|$($u.Title)"
                            Test-Check 'Library list filled' ($ui.GridLib.Items.Count -eq 15 -and $ui.TxtLibCount.Text -eq '15 songs') $ui.TxtLibCount.Text
                            Select-Songs @('Glass City', 'Paper Moons', 'Morning Tide', 'Wire Garden', 'Copper Sky')
                            Add-LibrarySelection
                            Test-Check 'Five songs added, in list order' ($script:Mix.Count -eq 5 -and $script:Mix[0].Number -eq '01' -and $script:Mix[4].Number -eq '05') (Get-Order)
                            Test-Check 'In mix ticks' ((Find-Song 'Glass City').InMix -and -not (Find-Song 'Harbour Lights').InMix) ''
                            Test-Check 'Copy name for the first song' ($script:Mix[0].CopyName -eq '01 - Kite Theory - Copper Sky.wma') $script:Mix[0].CopyName
                        }
                        5 {
                            $before = Get-Order
                            $ui.LstMix.SelectedItems.Clear(); [void]$ui.LstMix.SelectedItems.Add($script:Mix[2])
                            Move-MixSongs -1
                            Test-Check 'Up moves the song up and renumbers' ($script:Mix[1].Track.Title -eq ($before -split '\|')[2] -and $script:Mix[1].Number -eq '02') (Get-Order)
                            Move-MixSongs 1
                            Test-Check 'Down moves it back' ((Get-Order) -eq $before) (Get-Order)
                            [void]$ui.LstMix.SelectedItems.Add($script:Mix[3])
                            Remove-MixSongs
                            Test-Check 'Remove takes two out' ($script:Mix.Count -eq 3) (Get-Order)
                            Restore-Undo
                            Test-Check 'Undo puts them back in order' ((Get-Order) -eq $before) (Get-Order)
                            Invoke-Shuffle
                            Test-Check 'Shuffle keeps the same songs' ($script:Mix.Count -eq 5 -and ((@($script:Mix) | ForEach-Object { $_.Track.Title } | Sort-Object) -join '|') -eq ((($before -split '\|') | Sort-Object) -join '|')) (Get-Order)
                            Restore-Undo
                            Test-Check 'Undo after Shuffle' ((Get-Order) -eq $before) (Get-Order)
                            $ui.TxtSearch.Text = 'kite'
                        }
                        7 {
                            Test-Check 'Search narrows the list' ($ui.GridLib.Items.Count -eq 2 -and $ui.TxtLibCount.Text -like '2 of 15*') $ui.TxtLibCount.Text
                            $ui.BtnClearSearch.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            $ui.TxtMixName.Text = 'Road Trip'
                            Select-Songs @('Harbour Lights', 'Slow Signal', 'Coast Road', 'Club Lagoon', 'Radio Waves', 'Echo Rooms', 'Holding Pattern?', 'Small Hours', 'Silver Line', 'Night Ferry: Part 2')
                        }
                        9 {
                            Test-Check 'Clear empties the search' ($ui.TxtSearch.Text -eq '' -and $ui.GridLib.Items.Count -eq 15) ''
                            Select-Songs @('Harbour Lights', 'Slow Signal', 'Coast Road', 'Club Lagoon', 'Radio Waves', 'Echo Rooms', 'Holding Pattern?', 'Small Hours', 'Silver Line', 'Night Ferry: Part 2')
                            Add-LibrarySelection
                            Test-Check 'Fifteen songs in the mix' ($script:Mix.Count -eq 15) "$($script:Mix.Count)"
                            $hp = @($script:Mix | Where-Object { $_.Track.Title -eq 'Holding Pattern?' })[0]
                            Test-Check 'A ? in a title is left out of the copy name' ($hp.CopyName -match '^\d\d - Silver Pylon - Holding Pattern\.mp3$') $hp.CopyName
                            $nf = @($script:Mix | Where-Object { $_.Track.Title -eq 'Night Ferry: Part 2' })[0]
                            Test-Check 'A : in a title becomes a dash' ($nf.CopyName -match ' - Night Ferry - Part 2\.flac$') $nf.CopyName
                            $ui.CmbTarget.SelectedItem = $null
                            Update-Fill
                            Test-Check 'No target: the bar is against an audio CD' ($ui.TxtFill.Text -like '*of an 80-minute audio CD*' -and $ui.BarFill.Value -gt 50) "$($ui.TxtFill.Text) $([int]$ui.BarFill.Value)%"
                            Test-Check 'Audio CD line' ($ui.TxtCdLine.Text -like 'Audio CD (80 min): fits, * to spare*MP3 CD (700 MB): fits') $ui.TxtCdLine.Text
                            Test-Check 'Copy needs a target' (-not $ui.BtnCopy.IsEnabled) ''
                            [void](Select-Target 'drive')
                        }
                        10 {
                            Test-Check 'Stick chosen: the bar follows it' ($ui.TxtFill.Text -like '* of * free on MUSIC STICK (F:)') $ui.TxtFill.Text
                            Test-Check 'Copy button names the count' ($ui.BtnCopy.IsEnabled -and $ui.TxtCopyButton.Text -eq 'Copy 15 songs') $ui.TxtCopyButton.Text
                            Test-Check 'Own folder named after the mix' ($ui.TxtOwnFolder.Text -like '*("Road Trip")') $ui.TxtOwnFolder.Text
                            $ui.LstMix.SelectedItems.Clear(); $ui.LstMix.SelectedIndex = 3
                            Save-TestShot 'shot-mix.png'
                            Start-Copy
                        }
                        { $_ -ge 11 -and $_ -lt 120 -and (Test-Copying) } { $script:TestStep = 11; return }
                        12 {
                            $dest = Join-Path $env:MCB_FAKE_DRIVE 'Road Trip'
                            $got = @(Get-ChildItem -LiteralPath $dest -File | Sort-Object Name | ForEach-Object Name)
                            Test-Check 'Copied 15 songs and a playlist' ($got.Count -eq 16 -and $got[0] -like '01 - *' -and $got[14] -like '15 - *' -and $got[15] -eq 'Road Trip.m3u8') ($got -join ' | ')
                            $first = $script:Mix[0]
                            Test-Check 'Copies in mix order' ($got[0] -eq $first.CopyName) "$($got[0]) vs $($first.CopyName)"
                            $pl = [IO.File]::ReadAllText((Join-Path $dest 'Road Trip.m3u8'))
                            Test-Check 'Playlist lists the copy names in order' ($pl -match "#PLAYLIST:Road Trip" -and $pl.IndexOf($script:Mix[0].CopyName) -lt $pl.IndexOf($script:Mix[14].CopyName)) ''
                            Test-Check 'No part files left' (@(Get-ChildItem -LiteralPath $dest -Filter '*.mcb-part').Count -eq 0) ''
                            Test-Check 'Status says it copied' ($ui.TxtStatus.Text -like 'Copied 15 songs to F:\Road Trip (*') $ui.TxtStatus.Text
                            Test-Check 'Open folder and Eject shown' ($ui.BtnOpenDest.Visibility -eq 'Visible' -and $ui.BtnEject.Visibility -eq 'Visible') ''
                            $ui.LstMix.ScrollIntoView($script:Mix[0]); $ui.LstMix.UpdateLayout()
                            Save-TestShot 'shot-copied.png'
                            # Copy again: every file is there, so it asks; Skip keeps them.
                            $env:MCB_AUTO_ANSWER = 'alt'
                            Start-Copy
                        }
                        { $_ -ge 13 -and $_ -lt 120 -and (Test-Copying) } { $script:TestStep = 13; return }
                        14 {
                            Test-Check 'Second copy: Skip keeps the files there' ($ui.TxtStatus.Text -like 'Copied 0 songs*15 files were already there and kept*') $ui.TxtStatus.Text
                            # Cancel at the clash question copies nothing.
                            $env:MCB_AUTO_ANSWER = 'no'
                            Start-Copy
                            Test-Check 'Cancel at the question: no copy started' (-not (Test-Copying)) ''
                            $env:MCB_AUTO_ANSWER = 'yes'
                            # Import a playlist with a missing song.
                            Import-MixFile -Path (Join-Path (Split-Path -Parent $env:MCB_FAKE_DRIVE) 'Lists\Sunday.m3u8')
                            Test-Check 'Import adds 3 songs to the end, one not found' ($script:Mix.Count -eq 18 -and $script:Mix[17].Missing -and $script:Mix[15].Track.Title -eq 'Morning Tide') "$($script:Mix.Count) $($ui.TxtStatus.Text)"
                            Test-Check 'Missing songs are left out of the count' ($ui.TxtCopyButton.Text -eq 'Copy 17 songs') $ui.TxtCopyButton.Text
                            $file = Join-Path $script:DataDir 'saved-mix.json'
                            Save-MixFile $file
                            $m3u = Join-Path $script:DataDir 'saved-mix.m3u8'
                            Save-MixFile $m3u
                            Restore-Undo
                            Test-Check 'Undo takes the import back out' ($script:Mix.Count -eq 15) "$($script:Mix.Count)"
                            Import-MixFile -Path $file -Replace
                            Test-Check 'Open mix: 18 songs and its name' ($script:Mix.Count -eq 18 -and $ui.TxtMixName.Text -eq 'Road Trip') "$($script:Mix.Count) $($ui.TxtMixName.Text)"
                            Import-MixFile -Path $m3u -Replace
                            Test-Check 'Open an .m3u8 the app saved' ($script:Mix.Count -eq 18) "$($script:Mix.Count)"
                            Restore-Undo
                            $script:Settings.Pattern = 'title'; Update-Mix
                            Test-Check 'Copy names follow the setting' ($script:Mix[0].CopyName -notlike '*Neon Harbour*' -and $script:Mix[0].CopyName -like '01 - *') $script:Mix[0].CopyName
                            $script:Settings.Pattern = 'artist-title'; Update-Mix
                            Save-CurrentMix
                            Test-Check 'The mix is kept for next time' ((Get-Content -LiteralPath $script:CurrentPath -Raw) -match 'Road Trip') ''
                            $ui.LstMix.SelectedIndex = 1
                            $ui.GridLib.SelectedIndex = 4
                            $ui.LstMix.ScrollIntoView($script:Mix[0]); $ui.LstMix.UpdateLayout()
                            Save-TestShot 'shot-main.png'
                        }
                        15 { Show-TestDialog { Show-Help } 'shot-help.png' }
                        18 { Show-TestDialog { Show-About -Owner $script:Window } 'shot-about.png' }
                        21 { Show-TestDialog { Show-Settings } 'shot-settings.png' }
                        24 { Show-TestDialog { [void](Show-FoldersForm) } 'shot-folders.png' }
                        27 {
                            # Clear mix (asks; the test answers yes), then a bare start look.
                            Clear-Mix
                            Test-Check 'Clear mix empties it' ($script:Mix.Count -eq 0) ''
                            Restore-Undo
                            Write-AppLog ("TEST DONE: {0} failed" -f $script:TestFails)
                            $this.Stop()
                            if ($env:MCB_TEST_KEEP -ne '1') { $script:Window.Close() }
                        }
                    }
                } catch { Test-Check "Step $script:TestStep" $false "$($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
            })
        $t.Start()
    })
