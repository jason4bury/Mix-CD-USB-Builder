<#
.SYNOPSIS
    Draws Mix CD & USB Builder's icon: a silver CD and a USB stick on a solid ultramarine tile.

.DESCRIPTION
    Writes assets\Mix-CD-USB-Builder.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own
    size so small ones stay sharp) and assets\Mix-CD-USB-Builder.png (256 pixels, for the README and About
    box). The tile fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are
    stored as plain 32-bit bitmaps, not PNG (Windows' taskbar can show small PNG entries blank or faint);
    256 px is PNG. From 32 px the CD has a music note on its label and a USB stick in front of it; the
    smallest sizes show just the CD, big and clear.
    The colour is read from $script:AccentColour in src\Mix-CD-USB-Builder.ps1 unless -Colour is given.

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
if (-not $Colour) {
    $text = [IO.File]::ReadAllText((Join-Path $root 'src\Mix-CD-USB-Builder.ps1'))
    if ($text -match "AccentColour\s*=\s*'(#[0-9A-Fa-f]{6})'") { $Colour = $Matches[1] } else { $Colour = '#1E40AF' }
}
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function Add-Note([Drawing.Graphics]$G, [single]$Cx, [single]$Cy, [single]$H, [Drawing.Brush]$Brush) {
    <# A quaver: an oval head, a stem and a flag, about H tall, centred on (Cx, Cy). #>
    $hw = $H * 0.42; $hh = $H * 0.32
    $hx = $Cx - $H * 0.30; $hy = $Cy + $H * 0.5 - $hh
    $st = [Math]::Max(1.2, $H * 0.11)
    $state = $G.Save()
    $G.TranslateTransform($hx + $hw / 2, $hy + $hh / 2); $G.RotateTransform(-22)
    $G.FillEllipse($Brush, -$hw / 2, -$hh / 2, $hw, $hh)
    $G.Restore($state)
    $sx = $hx + $hw - $st * 0.6
    $G.FillRectangle($Brush, $sx, $Cy - $H * 0.5, $st, $H * 0.82)
    $flag = New-Object Drawing.Drawing2D.GraphicsPath
    $top = $Cy - $H * 0.5
    $flag.AddBezier($sx + $st, $top, $sx + $st + $H * 0.38, $top + $H * 0.14, $sx + $st + $H * 0.36, $top + $H * 0.36, $sx + $st + $H * 0.12, $top + $H * 0.52)
    $flag.AddLine($sx + $st + $H * 0.12, $top + $H * 0.52, $sx + $st, $top + $H * 0.3)
    $flag.CloseFigure()
    $G.FillPath($Brush, $flag)
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 40), [Math]::Min(255, $base.G + 44), [Math]::Min(255, $base.B + 40))
    $deep = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.62), [int]($base.G * 0.62), [int]($base.B * 0.66))
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.14 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $deep, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # The CD: silver, nearly as big as the tile (up and left a little when the stick is drawn).
    $cx = if ($small) { $s / 2 } else { $s * 0.44 }
    $cy = if ($small) { $s / 2 } else { $s * 0.44 }
    $rr = $s * $(if ($small) { 0.43 } else { 0.36 })
    $silverA = [Drawing.Color]::FromArgb(255, 250, 251, 255); $silverB = [Drawing.Color]::FromArgb(255, 190, 200, 226)
    $disc = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF ($cx - $rr), ($cy - $rr), (2 * $rr), (2 * $rr)), $silverA, $silverB, 45.0
    $g.FillEllipse($disc, $cx - $rr, $cy - $rr, 2 * $rr, 2 * $rr)
    if (-not $small) {
        # A rainbow-ish shine, then a faint ring.
        $shine = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(120, 140, 170, 255)), ([single]($s * 0.035))
        $q = $rr * 0.72
        $g.DrawArc($shine, $cx - $q, $cy - $q, 2 * $q, 2 * $q, 300, 70)
        $shine2 = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(90, 255, 170, 210)), ([single]($s * 0.03))
        $g.DrawArc($shine2, $cx - $q, $cy - $q, 2 * $q, 2 * $q, 120, 60)
        $ring = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(70, 30, 50, 110)), ([single][Math]::Max(1, $s / 96))
        $g.DrawEllipse($ring, $cx - $rr, $cy - $rr, 2 * $rr, 2 * $rr)
    }
    # The label in the tile's colour, and the hole.
    $lr = $rr * $(if ($small) { 0.42 } else { 0.46 })
    $g.FillEllipse((New-Object Drawing.SolidBrush $base), $cx - $lr, $cy - $lr, 2 * $lr, 2 * $lr)
    if ($Size -ge 32) {
        Add-Note $g ($cx + $lr * 0.06) ($cy - $lr * 0.04) ($lr * 1.15) ([Drawing.Brushes]::White)
    } else {
        $hr = [Math]::Max(1.0, $lr * 0.36)
        $g.FillEllipse((New-Object Drawing.SolidBrush $silverA), $cx - $hr, $cy - $hr, 2 * $hr, 2 * $hr)
    }

    if (-not $small) {
        # The USB stick, tilted, in front of the CD at the bottom right: a dark body with a white edge and a metal plug.
        $state = $g.Save()
        $g.TranslateTransform($s * 0.73, $s * 0.71); $g.RotateTransform(-40)
        $bw = $s * 0.22; $bh = $s * 0.40
        $edge = [single][Math]::Max(1.5, $s * 0.028)
        $body = New-RoundRect (-$bw / 2) (-$bh * 0.32) $bw $bh ($bw * 0.22)
        $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 14, 24, 64))), $body)
        $g.DrawPath((New-Object Drawing.Pen ([Drawing.Color]::White), $edge), $body)
        $pw = $bw * 0.62; $ph = $bh * 0.34
        $plug = New-RoundRect (-$pw / 2) (-$bh * 0.32 - $ph + $edge / 2) $pw $ph ($pw * 0.12)
        $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 226, 231, 240))), $plug)
        $g.DrawPath((New-Object Drawing.Pen ([Drawing.Color]::White), ($edge * 0.6)), $plug)
        $hole = [single]($pw * 0.22)
        $hy = -$bh * 0.32 - $ph * 0.62
        $g.FillRectangle((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 60, 70, 100))), -$pw * 0.3, $hy, $hole, $hole)
        $g.FillRectangle((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 60, 70, 100))), $pw * 0.3 - $hole, $hy, $hole, $hole)
        # A light on the stick, in the tile's lighter colour.
        $dot = $bw * 0.2
        $g.FillEllipse((New-Object Drawing.SolidBrush $top), -$dot / 2, $bh * 0.38, $dot, $dot)
        $g.Restore($state)
    }
    $g.Dispose()
    return $bmp
}

function ConvertTo-IconDib([Drawing.Bitmap]$Bmp) {
    <# A plain 32-bit bitmap entry (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask). #>
    $size = $Bmp.Width
    $rect = New-Object Drawing.Rectangle 0, 0, $size, $size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    for ($y = 0; $y -lt $size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([Math]::Ceiling($size / 32.0) * 4) * $size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) {
        $img.Save((Join-Path $OutDir 'Mix-CD-USB-Builder.png'), [Drawing.Imaging.ImageFormat]::Png)
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray()
    } else { $bytes = ConvertTo-IconDib $img }
    $img.Dispose()
    , $bytes
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $entries[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($e in $entries) { $bw.Write($e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Mix-CD-USB-Builder.ico'), $out.ToArray())
Write-Output "Mix-CD-USB-Builder.ico ($($sizes -join ', ') px) and Mix-CD-USB-Builder.png in $OutDir, colour $Colour"
