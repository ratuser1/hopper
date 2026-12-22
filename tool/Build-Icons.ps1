# Run with Windows PowerShell to regenerate the Hopper launcher and tray resources.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$res = Join-Path $root 'android\app\src\main\res'

function New-HopperIconPng([int]$Size) {
    $bitmap = [Drawing.Bitmap]::new($Size, $Size)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $stream = [IO.MemoryStream]::new()
    $brush = [Drawing.SolidBrush]::new([Drawing.Color]::Transparent)
    $pen = [Drawing.Pen]::new([Drawing.ColorTranslator]::FromHtml('#2F2A24'), 9.0)
    try {
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.PixelOffsetMode = 'HighQuality'
        $graphics.ScaleTransform($Size / 100.0, $Size / 100.0)
        $pen.StartCap = $pen.EndCap = [Drawing.Drawing2D.LineCap]::Round
        if ($Size -ge 32) {
            $brush.Color = [Drawing.ColorTranslator]::FromHtml('#F4EEE3')
            $graphics.FillEllipse($brush, 1, 1, 98, 98)
            $brush.Color = [Drawing.ColorTranslator]::FromHtml('#D8E2CA')
            $graphics.FillEllipse($brush, 5, 5, 90, 90)
            $brush.Color = [Drawing.ColorTranslator]::FromHtml('#B7CDB0')
            $graphics.FillEllipse($brush, 10, 10, 80, 80)
        } else {
            $brush.Color = [Drawing.ColorTranslator]::FromHtml('#B7CDB0')
            $graphics.FillEllipse($brush, 1, 1, 98, 98)
            $pen.Width = 10.5
        }
        $graphics.DrawArc($pen, 26, 28, 48, 48, -52, 284)
        $graphics.DrawLine($pen, 50, 24, 50, 49)
        $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
        return ,$stream.ToArray()
    } finally {
        $graphics.Dispose()
        $brush.Dispose()
        $pen.Dispose()
        $bitmap.Dispose()
        $stream.Dispose()
    }
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$images = @{}
foreach ($size in $sizes) { $images[$size] = New-HopperIconPng $size }
$ico = [IO.MemoryStream]::new()
$writer = [IO.BinaryWriter]::new($ico)
try {
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    foreach ($size in $sizes) {
        $writer.Write([byte]($size % 256))
        $writer.Write([byte]($size % 256))
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([uint32]$images[$size].Length)
        $writer.Write([uint32]$offset)
        $offset += $images[$size].Length
    }
    foreach ($size in $sizes) { $writer.Write([byte[]]$images[$size]) }
    [IO.File]::WriteAllBytes((Join-Path $root 'windows\runner\resources\app_icon.ico'), $ico.ToArray())
} finally {
    $writer.Dispose()
    $ico.Dispose()
}
$androidSizes = @{mdpi=48; hdpi=72; xhdpi=96; xxhdpi=144; xxxhdpi=192}
foreach ($entry in $androidSizes.GetEnumerator()) {
    $path = Join-Path $res "mipmap-$($entry.Key)\ic_launcher.png"
    [IO.File]::WriteAllBytes($path, (New-HopperIconPng $entry.Value))
}
