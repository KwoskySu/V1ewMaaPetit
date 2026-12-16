$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$source = [Drawing.Image]::FromFile((Join-Path $root 'branding\yunguo.png'))
function Get-PetitLauncherBitmap([int]$size) {
    $bitmap = [Drawing.Bitmap]::new($size, $size)
    $drawing = [Drawing.Graphics]::FromImage($bitmap)
    $drawing.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $drawing.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $drawing.DrawImage($source,0,0,$size,$size)
    $drawing.Dispose()
    return $bitmap
}
$res=Join-Path $root 'android\app\src\main\res'
[IO.Directory]::CreateDirectory((Join-Path $res 'drawable-nodpi')) | Out-Null
[IO.Directory]::CreateDirectory((Join-Path $root 'branding\android')) | Out-Null
$map = @{mdpi=48; hdpi=72; xhdpi=96; xxhdpi=144; xxxhdpi=192}
foreach($entry in $map.GetEnumerator()) {
    $img=Get-PetitLauncherBitmap $entry.Value
    $img.Save((Join-Path $root ("branding\android\icon-" + $entry.Key + ".png")),[Drawing.Imaging.ImageFormat]::Png)
    $img.Dispose()
}
$img=Get-PetitLauncherBitmap 512
$img.Save((Join-Path $res "drawable-nodpi\yunguo.png"), [Drawing.Imaging.ImageFormat]::Png)
$img.Save((Join-Path $root "assets\yunguo.png"), [Drawing.Imaging.ImageFormat]::Png)
$img.Dispose()
function Write-PetitIconFile([string]$path, [int[]]$sizes) {
    $data = [Collections.Generic.List[byte[]]]::new()
    $dest = [IO.BinaryWriter]::new([IO.File]::Create($path))
    try {
        $dest.Write([uint16]0)
        $dest.Write([uint16]1)
        $dest.Write([uint16]$sizes.Count)
        $offset=6+16*$sizes.Count
        foreach ($sz in $sizes) {
            $bitmap = Get-PetitLauncherBitmap $sz
            $stream=[IO.MemoryStream]::new()
            $bitmap.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
            $bitmap.Dispose()
            $dest.Write([byte]($sz % 256))
            $dest.Write([byte]($sz % 256))
            $dest.Write([uint16]0)
            $dest.Write([uint16]1)
            $dest.Write([uint16]32)
            $dest.Write([uint32]$stream.Length)
            $dest.Write([uint32]$offset)
            $offset+=$stream.Length
            $data.Add($stream.ToArray())
            $stream.Dispose()
        }
        foreach($bytes in $data) { $dest.Write([byte[]]$bytes) }
    } finally {
        $dest.Dispose()
    }
}

try {
    Write-PetitIconFile (Join-Path $root 'windows\runner\resources\app_icon.ico') @(16,24,32,48,64,128,256)
    $web = Join-Path (Split-Path -Parent $root) 'web'
    if (Test-Path -LiteralPath (Join-Path $web 'home.html') -PathType Leaf) {
        Write-PetitIconFile (Join-Path $web 'favicon.ico') @(16,24,32,48)
        Copy-Item -LiteralPath (Join-Path $root 'branding\android\icon-xxhdpi.png') -Destination (Join-Path $web 'viewmaapetit.png') -Force
        Copy-Item -LiteralPath (Join-Path $root 'branding\android\icon-xxxhdpi.png') -Destination (Join-Path $web 'apple-touch-icon.png') -Force
    }
} finally {
    $source.Dispose()
}
