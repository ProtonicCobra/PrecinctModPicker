# Draws the app icon (a police-style badge) and writes src\app.ico with PNG-compressed 16..256 px images.
param([string]$Out = (Join-Path $PSScriptRoot '..\src\app.ico'))
Add-Type -AssemblyName System.Drawing

function New-IconBitmap([int]$S) {
    $bmp = New-Object Drawing.Bitmap($S, $S, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    function P([double]$x, [double]$y) { New-Object Drawing.PointF(([single]($x * $S)), ([single]($y * $S))) }

    # rounded navy tile
    $r = [single]($S * 0.2); $w = [single]($S - 1)
    $tile = New-Object Drawing.Drawing2D.GraphicsPath
    $tile.AddArc(0, 0, $r, $r, 180, 90); $tile.AddArc($w - $r, 0, $r, $r, 270, 90)
    $tile.AddArc($w - $r, $w - $r, $r, $r, 0, 90); $tile.AddArc(0, $w - $r, $r, $r, 90, 90); $tile.CloseFigure()
    $bg = New-Object Drawing.Drawing2D.LinearGradientBrush((P 0 0), (P 0 1), [Drawing.Color]::FromArgb(36, 72, 140), [Drawing.Color]::FromArgb(14, 28, 64))
    $g.FillPath($bg, $tile)

    # gold shield
    $shield = New-Object Drawing.Drawing2D.GraphicsPath
    $shield.AddPolygon([Drawing.PointF[]]@((P 0.5 0.12), (P 0.82 0.24), (P 0.78 0.58), (P 0.5 0.88), (P 0.22 0.58), (P 0.18 0.24)))
    $gold = New-Object Drawing.Drawing2D.LinearGradientBrush((P 0 0.1), (P 0 0.9), [Drawing.Color]::FromArgb(255, 222, 120), [Drawing.Color]::FromArgb(214, 150, 30))
    $g.FillPath($gold, $shield)
    if ($S -ge 32) {
        $pen = New-Object Drawing.Pen([Drawing.Color]::FromArgb(120, 70, 10), [single][Math]::Max(1, $S / 40))
        $g.DrawPath($pen, $shield)
    }

    # navy five-point star
    $pts = New-Object System.Collections.Generic.List[Drawing.PointF]
    for ($i = 0; $i -lt 10; $i++) {
        $rad = if ($i % 2 -eq 0) { 0.2 } else { 0.085 }
        $a = -[Math]::PI / 2 + $i * [Math]::PI / 5
        $pts.Add((P (0.5 + $rad * [Math]::Cos($a)) (0.5 + $rad * [Math]::Sin($a))))
    }
    $g.FillPolygon((New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(20, 40, 90))), $pts.ToArray())
    $g.Dispose()
    return $bmp
}

$sizes = @(256, 128, 64, 48, 32, 24, 16)
$images = foreach ($s in $sizes) {
    $ms = New-Object IO.MemoryStream
    $b = New-IconBitmap $s; $b.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
    , $ms.ToArray()
}
$fs = [IO.File]::Create([IO.Path]::GetFullPath($Out))
$bw = New-Object IO.BinaryWriter($fs)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $d = $images[$i]
    $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$d.Length); $bw.Write([uint32]$offset)
    $offset += $d.Length
}
foreach ($d in $images) { $bw.Write($d) }
$bw.Close()
"Wrote $Out"
